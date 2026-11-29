// Playlist redesign, iOS < 26: the chips over a playlist's first track (the genres of Liked Songs) on glass.
//
// Tree: a cell of the list holding CollectionSongs_PlaylistImpl's CSNestedChipsElement, whose
// NestedChipsView scrolls a row of Encore ChipViews. The glass is the Kit's (Kit/SGRChips.h), the same
// the chips of Recents have.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"

static char kActionGlassKey, kActionDimKey;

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
            if ([NSStringFromClass(layer.class) hasSuffix:@"BackgroundLayer"]) layer.hidden = YES;
    }
    SGRDarkenGlass(pane, &kActionDimKey, button.bounds.size.height / 2, SGRBarDim);
}

static BOOL isChipsCell(UIView *cell) {
    for (UIView *sub in cell.subviews) {
        if ([NSStringFromClass(sub.class) containsString:@"CSNestedChipsElement"]) return YES;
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
    SGRequireClasses(@[@"_TtC35ListUXPlatform_FreeTierPlaylistImpl25ElementCollectionViewCell",
                       @"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView"]);
}
