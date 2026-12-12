#import <UIKit/UIKit.h>

@interface SGRSheetRow : NSObject
@property (nonatomic, strong) NSIndexPath *path;
@property (nonatomic, weak) UIControl *control;
// A page's row in a table: the page's table, not the sheet's.
@property (nonatomic, weak) UITableView *table;
@property (nonatomic, copy) NSString *title, *subtitle, *identifier;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) BOOL enabled, checked;
// The quick item this row is, by its row title in quickItems(); nil for none.
@property (nonatomic, copy) NSString *quick;
@end

SGRSheetRow *SGRContextMenuReadRow(UITableView *table, NSIndexPath *path);

UIImage *SGRContextMenuGlyph(UIView *root, NSString *title);

UIImage *SGRContextMenuStoredGlyph(NSString *title, NSDictionary *row);

void SGRContextMenuStoreGlyphs(NSArray<NSArray<SGRSheetRow *> *> *groups);

BOOL SGRContextMenuChecked(UIView *row);

NSArray<UILabel *> *SGRContextMenuLabels(UIView *root);

BOOL SGRContextMenuShows(UIView *view);

BOOL SGRContextMenuShowsIn(UIView *view, UIView *root);

void SGRWatchLibraryCreateMenu(UIView *source);
void SGRNoteLibraryCreateSource(UIView *source);
UIView *SGRTakeLibraryCreateSource(void);
Class SGRLibraryCreateSheetClass(void);
NSArray<SGRSheetRow *> *SGRReadLibraryCreateRows(UIView *root);
