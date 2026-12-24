#import "Core/SGCore.h"
#import "SGRSideways.h"
#import "SGRWide.h"
#import "SGRHeaderInfo.h"
#import "SGRTokens.h"
#import "SGRRestyle.h"
#import <objc/runtime.h>

// No phone is this wide upright (440pt at most), and none is narrower on its side (667pt at least).
static const CGFloat kSidewaysWidth = 500;
// The cover, level with the back button, and what is left under it before the first song: with 20pt, a playlist's bar
// began to show its title before the page was scrolled (from a header of 247pt down, 9.2.10, 2026-12-22).
static const CGFloat kCover = 200, kCoverBelow = 24, kCoverGap = 28;
// How far in the text of Spotify's column of songs is (9.2.10, 2026-12-22).
static const CGFloat kColumnInset = 16;
const CGFloat SGRSidewaysCornerTop = 24;
// More than any bar or island takes off a side: Spotify's player, open over a page of an iPhone Duo.
static const CGFloat kPlayerLeast = 200;
static const CGFloat kUnderPlayer = 48;

BOOL SGRAppTurns(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = SGHidden(SGRKeyAppLandscape) && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone; });
    return on;
}

BOOL SGRSidewaysWidth(CGFloat width) {
    return SGRAppTurns() && width > kSidewaysWidth;
}

BOOL SGRWideBothWays(CGSize size) {
    return MIN(size.width, size.height) > kSidewaysWidth;
}

BOOL SGRSideways(UIView *view) {
    // An open iPhone Duo is laid out as an iPad is.
    if (SGRWideBothWays(view.window.bounds.size)) return NO;
    return SGRSidewaysWidth(view.bounds.size.width);
}

UIEdgeInsets SGRSideInsets(UIView *view) {
    // The window's: a page that turned under the player has its own only after its last pass.
    UIEdgeInsets safe = view.window.safeAreaInsets;
    // Except beside a player that lies over the page, which only the page is told of.
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && SGRWideBothWays(view.window.bounds.size)) {
        UIEdgeInsets own = view.safeAreaInsets;
        if (own.left > safe.left + kPlayerLeast) safe.left = own.left;
        if (own.right > safe.right + kPlayerLeast) safe.right = own.right;
    }
    if (!SGRSideways(view) && fabs(safe.left - safe.right) < 1) return UIEdgeInsetsZero;
    return UIEdgeInsetsMake(0, safe.left, 0, safe.right);
}

CGFloat SGRContentStart(UIView *header) {
    UIEdgeInsets sides = SGRSideInsets(header), own = header.safeAreaInsets;
    return SGRSideMargin + (SGRRightToLeft(header) ? MAX(sides.right, own.right) : MAX(sides.left, own.left));
}

CGRect SGRCoverAcross(UIView *host) {
    CGFloat width = host.bounds.size.width;
    UIEdgeInsets side = SGRSideInsets(host);
    if (MAX(side.left, side.right) < kPlayerLeast) return CGRectMake(0, 0, width, 0);
    CGFloat middle = (side.left + width - side.right) / 2;
    // The player's corners are round, so the cover goes on under them where its far side has no bar to go under.
    CGFloat half = MAX(MIN(middle, width - middle), (width - side.left - side.right) / 2 + kUnderPlayer);
    return CGRectMake(middle - half, 0, 2 * half, 0);
}

void SGRFadeUnderPlayer(UIView *cover, UIView *host) {
    static char kFadeKey;
    CAGradientLayer *fade = objc_getAssociatedObject(cover, &kFadeKey);
    UIEdgeInsets side = SGRSideInsets(host);
    if (MAX(side.left, side.right) < kPlayerLeast) {
        if (fade && cover.layer.mask == fade) cover.layer.mask = nil;
        return;
    }
    if (!fade) {
        fade = [CAGradientLayer layer];
        fade.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor];
        objc_setAssociatedObject(cover, &kFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat width = cover.bounds.size.width;
    // Taller than any pull makes the cover, so a scroll has nothing to place.
    CGRect frame = CGRectMake(0, 0, width, 4000);
    if (cover.layer.mask == fade && CGRectEqualToRect(fade.frame, frame)) return;
    BOOL left = side.left > side.right;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    fade.frame = frame;
    fade.startPoint = CGPointMake(left ? 0 : 1, 0);
    fade.endPoint = CGPointMake(left ? kUnderPlayer / width : 1 - kUnderPlayer / width, 0);
    cover.layer.mask = fade;
    [CATransaction commit];
}

void SGRLayOutAgain(UIView *page) {
    __weak UIView *weakPage = page;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakPage setNeedsLayout]; });
}

CGRect SGRHeaderRoom(UIView *header) {
    return SGRSideways(header) ? SGRSidewaysHeaderIn(header).text : UIEdgeInsetsInsetRect(header.bounds, SGRSideInsets(header));
}

CGFloat SGRSidewaysCornerSide(UIView *page) {
    return MAX(16, (page.window ?: page).safeAreaInsets.left - 24);
}

static CGFloat coverSide(void) {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    return round(MIN(kCover, MIN(screen.width, screen.height) / 2));
}

CGFloat SGRSidewaysHeaderHeight(void) {
    return SGRSidewaysCornerTop + coverSide() + kCoverBelow;
}

SGRSidewaysHeader SGRSidewaysHeaderIn(UIView *header) {
    CGFloat width = header.bounds.size.width, side = coverSide();
    UIEdgeInsets safe = (header.window ?: header).safeAreaInsets;
    CGFloat edge = (width - MIN(SGRHeaderColumn, width - safe.left - safe.right)) / 2 + kColumnInset;
    // In line with the songs, or past the back button where the column starts under it.
    CGFloat corner = SGRSidewaysCornerSide(header) + SGRGlassCircleSize + kColumnInset;
    CGRect cover = CGRectMake(round(MAX(edge, corner)), SGRSidewaysCornerTop, side, side);
    CGFloat x = CGRectGetMaxX(cover) + kCoverGap;
    CGRect text = CGRectMake(x, CGRectGetMinY(cover), MAX(0, width - MAX(edge, corner) - x), side + SGRHeaderInfoBottom);
    if (header.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) {
        cover.origin.x = width - CGRectGetMaxX(cover);
        text.origin.x = width - CGRectGetMaxX(text);
    }
    return (SGRSidewaysHeader){cover, text};
}

CGRect SGRSidewaysCoverIn(UIView *header) {
    return SGRSideways(header) ? SGRSidewaysHeaderIn(header).cover : CGRectZero;
}

void SGRForgetSideways(UIView *header, void (^forget)(void)) {
    static char kWasKey;
    if (header.bounds.size.width < 1) return;
    // The text's width and not the header's: before the header has a window, a Duo's side is not known.
    CGFloat width = SGRHeaderRoom(header).size.width;
    // And whether the page has two columns: a window made taller ends those at the same width.
    for (UIView *up = header; up; up = up.superview) if ([SGRWidePane on:up]) width += 10000;
    NSNumber *was = objc_getAssociatedObject(header, &kWasKey), *now = @(width);
    if ([now isEqual:was]) return;
    objc_setAssociatedObject(header, &kWasKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!was || SGRSideways(header)) return;
    forget();
    __weak UIView *weakHeader = header;
    void (^again)(void) = ^{
        if (!weakHeader || SGRSideways(weakHeader)) return;
        forget();
        // Up to the page: Spotify observes an album's header, which then no longer tells of its own passes.
        for (UIView *up = weakHeader; up; up = up.superview) [up setNeedsLayout];
    };
    dispatch_async(dispatch_get_main_queue(), again);
    // An album's header has its height back only late in the turn.
    [header.window.rootViewController.transitionCoordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) { again(); }];
}
