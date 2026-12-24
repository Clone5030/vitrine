#import <UIKit/UIKit.h>

@interface SGRSheetRow : NSObject
@property (nonatomic, strong) NSIndexPath *path;
@property (nonatomic, weak) UIControl *control;
// A page's row in a table: the page's table, not the sheet's.
@property (nonatomic, weak) UITableView *table;
@property (nonatomic, copy) NSString *title, *subtitle, *identifier;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) BOOL enabled, checked;
// A real native playback control, not a row selection. Re-resolve on tap.
// 0 = table cell, 1 = table header, 2 = table footer.
@property (nonatomic) BOOL nativePlay;
@property (nonatomic) NSInteger nativePlaySlot;
@property (nonatomic, weak) UIView *nativePlayRoot;
@property (nonatomic, copy) NSString *nativePlayOwner;
// The quick item this row is, by its row title in quickItems(); nil for none.
@property (nonatomic, copy) NSString *quick;
@end

// Whether `presented` is what UIKit puts up for a context menu of its own (a button's or an interaction's), with a preview
// or without: UIKit presents it with a transitioning delegate of its own. An alert has one too and is not counted.
BOOL SGRContextMenuIsSystem(UIViewController *presented);
// A presented page kept hidden (its container clear, taking no touches) shown where it is: it slides up as its dimming fades
// in, or only fades in under Reduce Motion.
void SGRContextMenuShowPage(UIViewController *page);
BOOL SGRContextMenuIsPlayTitle(NSString *title);
UIControl *SGRContextMenuPlayControl(UIView *root);
BOOL SGRContextMenuPlayEnabled(UIControl *control, UIView *root);
SGRSheetRow *SGRContextMenuReadRow(UITableView *table, NSIndexPath *path);
SGRSheetRow *SGRContextMenuReadDJRow(UITableView *table, NSIndexPath *path);
// Where a row read earlier is in its table now, by its title and identifier: Spotify can change the rows while the menu
// is up. Nil when it is gone, or when several rows elsewhere in the table match.
NSIndexPath *SGRContextMenuFindRow(UITableView *table, SGRSheetRow *row);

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
