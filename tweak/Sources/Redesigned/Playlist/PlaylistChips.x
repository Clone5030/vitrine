// Playlist redesign, iOS < 26: the chips over a playlist's first track (the genres of Liked Songs) on glass.
//
// Tree: a cell of the list holding CollectionSongs_PlaylistImpl's CSNestedChipsElement, whose
// NestedChipsView scrolls a row of Encore ChipViews. The glass is the Kit's (Kit/SGRChips.h), the same
// the chips of Recents have.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"

static char kActionGlassKey, kActionDimKey, kToolbarFadeKey, kToolbarFadeStateKey, kToolbarFindKey;
@interface SGRToolbarFadeState : NSObject
@property(nonatomic, copy) NSIndexPath *path;
@property(nonatomic) CGFloat threshold, width;
@end
@implementation SGRToolbarFadeState
@end

// The horizontal chip collection is nested inside the playlist's vertical
// list. Read the toolbar's position in the page, not its horizontal offset.
static void fadeToolbar(UIView *toolbar, UIScrollView *list, UIView *page) {
    if (!toolbar.window || ![toolbar isDescendantOfView:list]) return;
    // A sticky toolbar can be placed again by its own layout. Use the actual
    // collection cell's original item position, not the toolbar's pinned frame.
    UICollectionView *collection = (UICollectionView *)list;
    UICollectionViewCell *cell = nil;
    for (UIView *v = toolbar.superview; v && v != list; v = v.superview) {
        if ([v isKindOfClass:UICollectionViewCell.class] && [v.superview isDescendantOfView:list]) {
            NSIndexPath *path = [collection indexPathForCell:(UICollectionViewCell *)v];
            if (path) { cell = (UICollectionViewCell *)v; break; }
        }
    }
    CGRect frame = [toolbar convertRect:toolbar.bounds toView:page];
    NSIndexPath *path = cell ? [collection indexPathForCell:cell] : nil;
    UICollectionViewLayoutAttributes *attributes = path ? [collection.collectionViewLayout layoutAttributesForItemAtIndexPath:path] : nil;
    if (attributes) frame = [list convertRect:attributes.frame toView:page];
    CGFloat edge = page.safeAreaInsets.top + 44;
    CGFloat offset = list.contentOffset.y;
    CGFloat candidate = CGRectGetMaxY(frame) + offset - edge;
    CGFloat height = MAX(1, CGRectGetHeight(frame));
    SGRToolbarFadeState *state = objc_getAssociatedObject(list, &kToolbarFadeStateKey);
    // Sticky layout may move the item back down while the user is still
    // scrolling away from the top. Do not let that move the fade threshold.
    if (!state || (path && ![state.path isEqual:path]) || fabs(state.width-list.bounds.size.width) > 1) {
        state = [SGRToolbarFadeState new];
        state.path = path;
        state.width = list.bounds.size.width;
        state.threshold = candidate;
        objc_setAssociatedObject(list, &kToolbarFadeStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        CGFloat rest = SGRPlaylistRestingOffset(list);
        BOOL atRest = isfinite(rest) && offset <= rest+2 && candidate-offset >= height;
        if (atRest) state.threshold = candidate;
        else state.threshold = MIN(state.threshold, candidate);
    }
    CGFloat alpha = MAX(0, MIN(1, (state.threshold-offset) / height));
    // Own the chip collection's layer, not the toolbar's native alpha. The
    // model repeatedly restores toolbar alpha during sticky-cell layout.
    for (UIView *part in toolbar.subviews) {
        if (![NSStringFromClass(part.class) isEqualToString:@"Toolbar_Core.ToolbarChipCollectionView"]) continue;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        if (fabs(part.layer.opacity-alpha) > 0.005) part.layer.opacity = alpha;
        [CATransaction commit];
        part.userInteractionEnabled = alpha > 0.05;
    }
}

static void fadeToolbarInPage(UIView *toolbar) {
    for (UIView *v = toolbar.superview; v; v = v.superview) {
        if (![v isKindOfClass:UICollectionView.class] || ![v.accessibilityIdentifier isEqualToString:SGRPlaylistListIdentifier]) continue;
        UIView *page = SGRPlaylistPageOf(v);
        if (page) fadeToolbar(toolbar, (UIScrollView *)v, page);
        return;
    }
}

static void glassToolbarChip(UIView *button) {
    if (!button.window || button.bounds.size.width <= 1) return;
    UIView *toolbar = nil;
    UIScrollView *list = nil;
    for (UIView *v = button.superview; v; v = v.superview) {
        if ([NSStringFromClass(v.class) isEqualToString:@"Toolbar_Core.ToolbarBarView"]) toolbar = v;
        if ([v isKindOfClass:UIScrollView.class] && [v.accessibilityIdentifier isEqualToString:SGRPlaylistListIdentifier]) {
            list = (UIScrollView *)v; break;
        }
    }
    UIView *page = list ? SGRPlaylistPageOf(list) : nil;
    if (!toolbar || !page || ![list isKindOfClass:UICollectionView.class]) return;
    // Native chip backgrounds are a full-size UIView with a nested blur,
    // while glyphs and captions sit in a smaller inset content view.
    UIView *glass = SGRGlassEncoreButton(button, &kActionGlassKey, NO);
    if (glass) {
        for (UIView *part in button.subviews) {
            if (part == glass || !CGSizeEqualToSize(part.bounds.size, button.bounds.size)) continue;
            if ([NSStringFromClass(part.class) containsString:@"Loading"]) continue;
            part.backgroundColor = UIColor.clearColor;
            for (UIView *sub in part.subviews)
                if ([sub isKindOfClass:UIVisualEffectView.class]) SGRConceal(sub);
        }
        SGRDarkenGlass(glass, &kActionDimKey, button.bounds.size.height / 2, SGRBarDim);
    }
    fadeToolbar(toolbar, list, page);
    __weak UIView *weakPage = page;
    // One observer per list, follows the current toolbar rather than a
    // recycled cell captured when the observer was installed.
    SGRFollowOffset(list, &kToolbarFadeKey, ^(UIScrollView *scroll) {
        UIView *owner = weakPage;
        if (!owner || !scroll.window) return;
        UIView *toolbar = SGFindRemembered(scroll, &kToolbarFindKey, ^BOOL(UIView *v) {
            return SGClassNamed(v.class, @"Toolbar_Core.ToolbarBarView");
        });
        if (toolbar) fadeToolbar(toolbar, scroll, owner);
    });
}

static void glassActionChip(UIView *button) {
    if (!button.window) return;
    BOOL isToolbarChip = NO;
    for (UIView *view = button.superview; view; view = view.superview) {
        NSString *name = NSStringFromClass(view.class);
        if ([name isEqualToString:@"Toolbar_Core.ToolbarChipCell"] ||
            [view.accessibilityIdentifier isEqualToString:SGRPlaylistCurationIdentifier]) {
            isToolbarChip = YES;
            break;
        }
        if ([view isKindOfClass:UIWindow.class]) break;
    }
    if (!isToolbarChip || !SGRPlaylistHeaderOf(button)) return;
    UIView *pane = SGRGlassEncoreButton(button, &kActionGlassKey, NO);
    if (!pane) return;
    for (UIView *part in button.subviews) {
        if (part == pane || !CGSizeEqualToSize(part.bounds.size, button.bounds.size)) continue;
        for (CALayer *layer in part.layer.sublayers)
            if (SGClassEndsWith(layer.class, @"BackgroundLayer")) layer.hidden = YES;
    }
    SGRDarkenGlass(pane, &kActionDimKey, button.bounds.size.height / 2, SGRBarDim);
}

static BOOL isChipsCell(UIView *cell) {
    for (UIView *sub in cell.subviews) {
        if (SGClassNamed(sub.class, @"CSNestedChipsElement")) return YES;
    }
    return NO;
}

%hook _TtC35ListUXPlatform_FreeTierPlaylistImpl25ElementCollectionViewCell
- (void)layoutSubviews {
    %orig;
    UIView *cell = (UIView *)self;
    if (isChipsCell(cell) && SGRPlaylistHeaderOf(cell)) SGRGlassChipsIn(cell);
}
%end

// The radio's chips (SessionControlImpl's SCFilterChipsElement) sit in a collection view of their own, whose items
// are made after the cell has been laid out, so the cell's pass above never meets them. Each chip is dressed as it
// comes into the window.
%hook _TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView
- (void)didMoveToWindow {
    %orig;
    UIView *chip = (UIView *)self;
    if (chip.window && SGRPlaylistHeaderOf(chip)) SGRGlassChipsIn(chip);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGBelowiOS26()) return;
    %init;
    Class actionButton = NSClassFromString(@"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button7Primary");
    SGRPassView(actionButton, ^(UIView *button) { glassActionChip(button); });
    SGRPassView(NSClassFromString(@"Toolbar_ChipKit.ToolbarChipControl"), ^(UIView *button) { glassToolbarChip(button); });
    SGRPassView(NSClassFromString(@"Toolbar_Core.ToolbarBarView"), ^(UIView *toolbar) { fadeToolbarInPage(toolbar); });
    SGRPassView(NSClassFromString(@"Toolbar_Core.ToolbarChipCollectionView"), ^(UIView *collection) {
        UIView *toolbar = collection.superview;
        if ([NSStringFromClass(toolbar.class) isEqualToString:@"Toolbar_Core.ToolbarBarView"]) fadeToolbarInPage(toolbar);
    });
    SGRequireClasses(@[@"_TtC35ListUXPlatform_FreeTierPlaylistImpl25ElementCollectionViewCell",
                       @"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView"]);
}
