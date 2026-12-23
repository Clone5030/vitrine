// The Sing page's and the Stage page's Voice model: the three models on the shared card (Shared/ModelDownload/SGModelPicker.h), with
// how clean each takes the voice out.
#import "Shared/ModelDownload/SGModelPicker.h"

@interface SGSingModelPicker : SGModelPicker
// `changed` runs after a model is chosen or removed, for the rest of the page.
- (instancetype)initWithChange:(void (^)(void))changed;
// What the Instruments model is for on this page, in place of Karaoke's own line.
@property (nonatomic, copy) NSString *instrumentsLine;
@end
