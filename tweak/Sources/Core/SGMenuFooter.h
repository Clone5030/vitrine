#import <UIKit/UIKit.h>

// The foot of the table in Spotify's context menu sheet, shared by the mod's rows. The sheet's own rows come from
// Swift factories with no way in, and a table has one footer, so the rows stand in a view that stacks them.
//
// Puts `row` there, as wide as the table and as high as it is now; called again on every layout, it changes something
// only when Spotify took the footer back or the width changed. NO, and nothing done, when the footer is another's.
BOOL SGMenuFooterPlace(UITableView *table, UIControl *row);
