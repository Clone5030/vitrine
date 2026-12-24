// Player redesign: where the rows under the cover stand. They end on the Music app's margin, and stand higher than Spotify
// puts them, with the room that frees above and below the controls.
//
// Tree: id=npv.bottomStackView arranges the units one under the other, each as wide as the player, with its content 24
// points in from both sides. On the widest iPhones the stack itself is 4 points in. The stack hangs from its bottom, and
// Spotify gives the cover the band over it. So the margin is the stack's own, and the room is its spacing after the progress bar and after the
// controls: Spotify places every row, and measures every title, for them itself.
//
// Called from the footer's pass (SGRPlayerLowerRow), which each layout of the stack runs again. Main thread only.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"

// The cover's margin at each side, and what the header takes under the safe area.
static const CGFloat kCoverMargin = 24, kHeader = 56;
// How much higher the title goes at most, which is the Music app's place at 440 x 956, and what stays free over and under
// the cover together. A smaller screen, or a row of chips over the title, leaves less: the cover keeps its size.
static const CGFloat kMostLift = 74, kFree = 32;
// The part of it between the progress bar and the controls.
static const CGFloat kOverControls = 0.36;

static char kInsetKey;

// The AI DJ's stack has the same identifier and units of its own, which take the stack's margins and hold the bar and the
// buttons in ways these measures do not fit.
BOOL SGRPlayerSpacesRows(UIStackView *stack) {
    if (![stack.accessibilityIdentifier isEqualToString:@"npv.bottomStackView"] || stack.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular) return NO;
    for (UIView *view in stack.arrangedSubviews) if (SGClassNamed(view.nextResponder.class, @"DJM")) return NO;
    return YES;
}

CGFloat SGRPlayerSide(UIStackView *stack) {
    return SGRPlayerSpacesRows(stack) ? 32 - CGRectGetMinX(stack.frame) : 24;
}

static UIView *arrangedOf(UIStackView *stack, UIView *view) {
    while (view && view.superview != stack) view = view.superview;
    return [stack.arrangedSubviews containsObject:view] ? view : nil;
}

static CGFloat spacingAfter(UIStackView *stack, UIView *view) {
    CGFloat spacing = view ? [stack customSpacingAfterView:view] : UIStackViewSpacingUseDefault;
    return spacing == UIStackViewSpacingUseDefault ? stack.spacing : spacing;
}

static void setSpacing(UIStackView *stack, UIView *view, CGFloat spacing) {
    if (fabs(spacingAfter(stack, view) - spacing) > 0.5) [stack setCustomSpacing:spacing afterView:view];
}

// The row of chips over the title ("Switch to video", a podcast's chapters). Once a song has had one, Spotify keeps the
// row at its height with every chip hidden.
static UIView *chipsOf(UIStackView *stack) {
    for (UIView *view in stack.arrangedSubviews) if (SGClassNamed(view.nextResponder.class, @"FloatingElementsUnit")) return view;
    return nil;
}

static UIStackView *chipRow(UIView *chips) {
    for (UIView *row in chips.subviews.firstObject.subviews) if ([row isKindOfClass:UIStackView.class]) return (UIStackView *)row;
    return nil;
}

static BOOL emptyRow(UIStackView *row) {
    for (UIView *chip in row.arrangedSubviews) if (!chip.hidden && chip.alpha > 0) return NO;
    return row != nil;
}

static CGFloat chipSpacing(UIStackView *stack, UIView *chips) {
    return emptyRow(chipRow(chips)) ? -CGRectGetHeight(chips.bounds) : stack.spacing;
}

// Closes the row while it is empty. A chip that comes or goes lays out its row and nothing over it.
static void closeChips(UIStackView *stack, UIView *chips) {
    UIStackView *row = chipRow(chips);
    if (!row) return;
    setSpacing(stack, chips, chipSpacing(stack, chips));
    if (SGRObservesLayout(row)) return;
    __weak UIStackView *under = stack;
    __weak UIView *unit = chips;
    SGRObserveLayout(row, ^(UIView *laidOut) {
        if (!under || !unit || !SGRPlayerSpacesRows(under) || fabs(spacingAfter(under, unit) - chipSpacing(under, unit)) <= 0.5) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *player = SGRPlayerSpotifyView();
            [under setNeedsLayout];
            if (!player.window || SGRPlayerIsTransitioning()) return;
            SGRAnimateLayout(player, ^{
                [player layoutIfNeeded];
                if (!SGRPlayerLyricsOpen()) return;
                // The title beside the lyrics' cover is placed from where its row was before this pass.
                [player setNeedsLayout];
                [player layoutIfNeeded];
            }, nil);
        });
    });
}

void SGRPlayerSpaceRows(UIStackView *stack, UIView *controls) {
    static char barKey;
    UIView *progress = SGRFindByIdentifier(stack, @"Components.UI.ProgressBarUnitNowPlaying", &barKey);
    UIView *bar = arrangedOf(stack, progress);
    if (!bar || !controls || bar == controls) return;
    UIView *chips = chipsOf(stack);
    // A player that scrolls, and the DJ's, have Spotify's own measures. One that was ordinary before (an iPhone Duo
    // opened) gets them back.
    if (!SGRPlayerSpacesRows(stack)) {
        if (!objc_getAssociatedObject(stack, &kInsetKey)) return;
        objc_setAssociatedObject(stack, &kInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        stack.layoutMarginsRelativeArrangement = NO;
        [stack setCustomSpacing:UIStackViewSpacingUseDefault afterView:bar];
        [stack setCustomSpacing:UIStackViewSpacingUseDefault afterView:controls];
        if (chips) [stack setCustomSpacing:UIStackViewSpacingUseDefault afterView:chips];
        return;
    }

    if (chips) closeChips(stack, chips);

    // Spotify's own margin, read once: units that took the stack's margins for theirs would answer each change with another.
    NSNumber *known = objc_getAssociatedObject(stack, &kInsetKey);
    CGFloat inset = known ? known.doubleValue : CGRectGetMinX([bar convertRect:progress.bounds fromView:progress]);
    if (inset > 0) {
        if (!known) objc_setAssociatedObject(stack, &kInsetKey, @(inset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGFloat side = MAX(0, SGRPlayerSide(stack) - inset);
        NSDirectionalEdgeInsets margins = NSDirectionalEdgeInsetsMake(0, side, 0, side);
        if (!stack.layoutMarginsRelativeArrangement || !NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(stack.directionalLayoutMargins, margins)) {
            stack.insetsLayoutMarginsFromSafeArea = NO;
            stack.directionalLayoutMargins = margins;
            stack.layoutMarginsRelativeArrangement = YES;
        }
    }

    // The title's place with nothing given here, and with the lyrics' room taken whether this song has any or not, so
    // the controls stand still from song to song.
    CGFloat given = spacingAfter(stack, bar) + spacingAfter(stack, controls), line = SGRPlayerLyricLineRoom() - SGRPlayerLyricLineGiven(stack);
    CGFloat title = CGRectGetMinY(stack.frame) + given - line;
    // The window's safe area: the player's own shrinks while it is on its way up.
    CGFloat cover = stack.frame.size.width + 2 * CGRectGetMinX(stack.frame) - 2 * kCoverMargin;
    CGFloat room = title - stack.window.safeAreaInsets.top - kHeader - cover - kFree;
    CGFloat lift = round(MAX(0, MIN(kMostLift, room))), over = round(lift * kOverControls);
    setSpacing(stack, bar, over);
    setSpacing(stack, controls, lift - over);

    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"redesign player: rows %.0fpt higher, room for %.0f, content %.0f in", lift, room, CGRectGetMinX(stack.frame) + inset); });
}
