#import "SGMenuFooter.h"

@interface SGMenuFooter : UIView
@end
@implementation SGMenuFooter
@end

BOOL SGMenuFooterPlace(UITableView *table, UIControl *row) {
    CGFloat width = table.bounds.size.width;
    UIView *placed = table.tableFooterView, *footer = placed;
    if (![footer isKindOfClass:SGMenuFooter.class]) {
        if (footer.bounds.size.height >= 1) return NO;
        // Spotify took the footer back: the rows come back together, in the view they were in.
        footer = row.superview ?: [SGMenuFooter new];
    }
    // The row's own width: the table widens its footer by itself, and not what stands in it.
    if (footer == placed && row.superview == footer && fabs(row.bounds.size.width - width) < 0.5) return YES;
    [footer addSubview:row];
    CGFloat y = 0;
    for (UIView *view in footer.subviews) {
        view.frame = CGRectMake(0, y, width, view.bounds.size.height);
        y = CGRectGetMaxY(view.frame);
    }
    footer.frame = CGRectMake(0, 0, width, y);
    table.tableFooterView = footer;
    [table invalidateIntrinsicContentSize];
    return YES;
}
