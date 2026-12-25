// Home's first cards stand under the header, upright and on its side, below iOS 26. The page is a stand-in: a header whose
// height goes with the page's width, and the feed's container tied to its bottom, as Spotify ties it.
#import <UIKit/UIKit.h>
#import "Core/SGUIMode.h"
#define SGBelowiOS26() YES
#import "HomeHeader.m"   // the .x through Logos (build.sh)

// Read as the program loads, unlike the functions that nothing here calls.
BOOL (^SGBarTabOpen)(NSString *ident);
const CGFloat SGRBarDim = 0;
const CGFloat SGRSideMargin = 0;
NSNotificationName const SGRPlayingColourDidChangeNotification = 0;
const CGFloat SGRGrid = 0;
const NSTimeInterval SGRCrossfade = 0;
// The hooks install nothing here.
BOOL SGRedesignedUI(void) { return NO; }
BOOL SGUseLegacyGlass(void) { return YES; }   // no room of the mod's between the header and the cards
NSString *const SGPlayerTransitionEndedNotification = @"SGPlayerTransitionEnded";
void SGRHoldClear(UIView *view) {}
void SGRHoldClearClass(Class cls) {}

@interface Feed : UIScrollView
@property (nonatomic, weak) UIView *page;
@property (nonatomic) CGFloat safeTop;   // the page's
@end
@implementation Feed
- (UIEdgeInsets)safeAreaInsets {
    return UIEdgeInsetsMake(MAX(0, self.safeTop - [self.superview convertPoint:self.frame.origin toView:self.page].y), 0, 0, 0);
}
@end

int main(void) {
    @autoreleasepool {
        UIView *page = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 844)], *element = [UIView new], *container = [UIView new];
        Feed *feed = [Feed new];
        container.accessibilityIdentifier = @"HomePageView-home";
        for (UIView *view in @[element, container, feed]) view.translatesAutoresizingMaskIntoConstraints = NO;
        [page addSubview:element];
        [page addSubview:container];
        [container addSubview:feed];
        feed.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        feed.page = page;
        NSLayoutConstraint *top = [element.topAnchor constraintEqualToAnchor:page.topAnchor], *height = [element.heightAnchor constraintEqualToConstant:50];
        [NSLayoutConstraint activateConstraints:@[top, height,
            [element.leadingAnchor constraintEqualToAnchor:page.leadingAnchor], [element.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
            [container.topAnchor constraintEqualToAnchor:element.bottomAnchor], [container.bottomAnchor constraintEqualToAnchor:page.bottomAnchor],
            [container.leadingAnchor constraintEqualToAnchor:page.leadingAnchor], [container.trailingAnchor constraintEqualToAnchor:page.trailingAnchor],
            [feed.topAnchor constraintEqualToAnchor:container.topAnchor], [feed.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
            [feed.leadingAnchor constraintEqualToAnchor:container.leadingAnchor], [feed.trailingAnchor constraintEqualToAnchor:container.trailingAnchor]]];
        struct { const char *what; CGSize size; CGFloat safe, header; } steps[] = {
            {"upright", {390, 844}, 47, 50}, {"on its side", {844, 390}, 0, 44}, {"upright again", {390, 844}, 47, 50}, {"a narrow window", {320, 700}, 24, 60},
        };
        int wrong = 0;
        for (size_t i = 0; i < sizeof steps / sizeof *steps; i++) {
            page.frame = (CGRect){CGPointZero, steps[i].size};
            top.constant = feed.safeTop = steps[i].safe;
            // The first pass comes before the page is laid out at its new size and before Spotify has sized the header, and the last finds everything in place.
            for (int pass = 0; pass < 3; pass++) {
                height.constant = pass ? steps[i].header : 0;
                [page setNeedsLayout];
                if (pass) [page layoutIfNeeded];
                liftFeed(element);
            }
            CGFloat first = CGRectGetMinY([container convertRect:feed.frame toView:page]) + feed.contentInset.top + feed.safeAreaInsets.top;
            BOOL right = fabs(first - CGRectGetMaxY(element.frame)) < 0.5 && fabs(CGRectGetMinY(container.frame)) < 0.5;
            printf("%s: %s, the header ends at %.0f and the first cards start at %.0f\n", right ? "ok" : "WRONG", steps[i].what, CGRectGetMaxY(element.frame), first);
            wrong += !right;
        }
        return wrong ? 1 : 0;
    }
}
