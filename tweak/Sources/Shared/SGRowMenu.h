// A row that opens a menu at a tap anywhere on it. Header only, so a harness that compiles a page needs no more source.
#import <UIKit/UIKit.h>

// Lays a clear pull-down button over `cell`, which VoiceOver reads as the row. A cell given one must have a reuse
// identifier of its own, or none: the button and what VoiceOver reads stay with it.
static inline void SGRowMenu(UITableViewCell *cell, NSString *label, NSString *value, UIMenu *menu) {
    static const NSInteger tag = 0x53474d55;
    UIButton *button = (UIButton *)[cell viewWithTag:tag];
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = tag;
        button.frame = cell.bounds;
        button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        button.showsMenuAsPrimaryAction = YES;
        [cell addSubview:button];
    }
    [cell bringSubviewToFront:button];
    button.menu = menu;
    button.accessibilityLabel = label;
    button.accessibilityValue = value;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.isAccessibilityElement = NO;
    cell.accessibilityElements = @[button];
}
