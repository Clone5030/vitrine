// Core/SGMenuFooter: the rows of the mod's at the foot of a context menu's table, on Mac Catalyst.
#import "Core/SGMenuFooter.h"

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
}

int main(void) {
    @autoreleasepool {
        UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 402, 400)];
        UIControl *a = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, 0, 56)], *b = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, 0, 60)];
        BOOL placed = SGMenuFooterPlace(table, a) && SGMenuFooterPlace(table, b);
        UIView *footer = table.tableFooterView;
        expect(placed && CGRectEqualToRect(a.frame, CGRectMake(0, 0, 402, 56)) && CGRectEqualToRect(b.frame, CGRectMake(0, 56, 402, 60)), @"two rows stand one under the other");
        expect(footer.bounds.size.height == 116, @"the footer is as high as both");
        SGMenuFooterPlace(table, a);
        SGMenuFooterPlace(table, b);
        expect(table.tableFooterView == footer && footer.subviews.count == 2 && b.frame.origin.y == 56, @"placing them again changes nothing");
        table.tableFooterView = nil;
        SGMenuFooterPlace(table, a);
        SGMenuFooterPlace(table, b);
        expect(table.tableFooterView == footer && footer.subviews.count == 2, @"a footer taken away comes back with both");
        table.bounds = CGRectMake(0, 0, 440, 400);
        SGMenuFooterPlace(table, a);
        expect(a.bounds.size.width == 440 && b.bounds.size.width == 440, @"a new width reaches both");
        UITableView *other = [[UITableView alloc] initWithFrame:table.frame];
        other.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 402, 30)];
        UIView *theirs = other.tableFooterView;
        expect(!SGMenuFooterPlace(other, [UIControl new]) && other.tableFooterView == theirs, @"a footer of Spotify's is left alone");
        printf(failures ? "%d failed\n" : "all hold\n", failures);
        return failures != 0;
    }
}
