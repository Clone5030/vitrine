// The Sing page's Voice model: the three models on a segmented control over one card for the one chosen, with what it
// is for, how clean it takes the voice out, its download and its removal.
#import <UIKit/UIKit.h>

@interface SGSingModelPicker : UITableViewCell
// `changed` runs after a model is chosen or removed, for the rest of the page.
- (instancetype)initWithChange:(void (^)(void))changed;
// Reads the model's state again; the cell also does so on each SGSingChangedNotification while it is on screen.
- (void)refresh;
@end
