// Core/SGMenuFooter: the rows of the mod's at the foot of a context menu's table, on Mac Catalyst.
#import "Core/SGMenuFooter.h"

// A row of the album's menu, which stands in the footer alone or in a plain view (AlbumQueueMenu.x, BatchTranslation.x).
@interface SGAlbumRow : UIControl
@end
@implementation SGAlbumRow
@end

// What a menu does as its footer changes: the new content size lays it out, and every row sees to its place again.
@interface SGMenuTable : UITableView
@property (nonatomic, copy) void (^layout)(void);
@end
@implementation SGMenuTable {
    int _depth;
}
- (void)setContentSize:(CGSize)size {
    BOOL changed = !CGSizeEqualToSize(size, self.contentSize);
    [super setContentSize:size];
    if (!changed || !self.layout) return;
    if (++_depth > 20) {
        printf("FAIL the rows of an album's menu take the footer from each other for ever\n");
        exit(1);
    }
    self.layout();
    _depth--;
}
@end

// Shared/LyricsTranslation's own placing (BatchTranslation.x, SGBatchTranslationInstall), in short; AlbumQueueMenu.x has the same.
static void placeAlbumRow(UITableView *table, UIControl *row) {
    UIView *existing = table.tableFooterView;
    if (existing == row || (existing && ![existing isKindOfClass:UIControl.class] && [existing.subviews containsObject:row])) return;
    CGFloat y = 0;
    UIView *container = [UIView new];
    for (UIView *view in !existing ? @[] : [existing isKindOfClass:UIControl.class] ? @[existing] : existing.subviews.copy) {
        view.frame = CGRectMake(0, y, 440, view.bounds.size.height);
        y = CGRectGetMaxY(view.frame);
        [container addSubview:view];
    }
    row.frame = CGRectMake(0, y, 440, 56);
    if (existing) {
        [container addSubview:row];
        container.frame = CGRectMake(0, 0, 440, y + 56);
    }
    table.tableFooterView = existing ? container : row;
}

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
        expect(a.bounds.size.width == 440 && b.bounds.size.width == 440 && b.frame.origin.y == 56, @"a new width reaches both, and they keep their order");
        UITableView *other = [[UITableView alloc] initWithFrame:table.frame];
        other.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 402, 30)];
        UIView *theirs = other.tableFooterView;
        expect(!SGMenuFooterPlace(other, [UIControl new]) && other.tableFooterView == theirs, @"a footer of Spotify's is left alone");
        for (int alone = 0; alone < 2; alone++) {
            UITableView *album = [[UITableView alloc] initWithFrame:table.frame];
            SGAlbumRow *first = [[SGAlbumRow alloc] initWithFrame:CGRectMake(0, 0, 440, 56)];
            SGAlbumRow *second = [[SGAlbumRow alloc] initWithFrame:CGRectMake(0, 0, 0, 60)];
            UIView *plain = [[UIView alloc] initWithFrame:first.frame];
            if (!alone) [plain addSubview:first];
            album.tableFooterView = alone ? first : plain;
            BOOL joined = SGMenuFooterPlace(album, second) && SGMenuFooterPlace(album, second);
            expect(joined && [album.tableFooterView.subviews isEqual:@[first, second]] && second.frame.origin.y == 56 && album.tableFooterView.bounds.size.height == 116,
                   alone ? @"a row joins an album row that stands alone" : @"a row joins an album row in a view of its own");
        }
        SGMenuTable *menu = [[SGMenuTable alloc] initWithFrame:table.frame];
        __weak SGMenuTable *weakMenu = menu;
        NSArray<UIControl *> *rows = @[[SGAlbumRow new], [SGAlbumRow new], [[SGAlbumRow alloc] initWithFrame:CGRectMake(0, 0, 0, 60)]];
        menu.layout = ^{
            placeAlbumRow(weakMenu, rows[0]);
            placeAlbumRow(weakMenu, rows[1]);
            SGMenuFooterPlace(weakMenu, rows[2]);
        };
        menu.layout();
        menu.layout();
        BOOL together = menu.tableFooterView.bounds.size.height == 172;
        for (UIControl *row in rows) together &= row.superview == menu.tableFooterView;
        expect(together, @"with two rows of an album's all three stand in the footer, and none is taken out again");
        printf(failures ? "%d failed\n" : "all hold\n", failures);
        return failures != 0;
    }
}
