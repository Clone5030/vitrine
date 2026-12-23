// The card of a store of downloads (SGModelStore.h): its models on a segmented control over one card for the one chosen, with
// what it is, its download and its removal. Karaoke's Voice model (Shared/Sing/SGSingModelPicker.m) and Vitrine DJ's song
// match (Shared/VitrineDJ/SGDJMatches.m) subclass it for their words.
#import <UIKit/UIKit.h>
#import "SGModelStore.h"

// A question with Cancel and `action`, both localized by the caller.
void SGModelAsk(NSString *title, NSString *message, NSString *action, BOOL destructive, void (^then)(void));

@interface SGModelPicker : UITableViewCell
// `titles` are the models' names and `name` the setting's, in English. `changed` runs after a model is chosen or removed, for
// the rest of the page.
- (instancetype)initWithStore:(SGModelStore *)store titles:(NSArray<NSString *> *)titles name:(NSString *)name changed:(void (^)(void))changed;
@property (nonatomic, readonly) SGModelStore *store;
// Reads the store again; the cell also does so on each of its notifications while it is on screen.
- (void)refresh;

#pragma mark - for a subclass, all localized but where it says English

- (NSString *)summaryOf:(NSInteger)model;
// How good a model is, of three steps, with a word for it, under this title; nil, the default, leaves the meter out.
@property (nonatomic, readonly) NSString *meterTitle;
- (NSInteger)stepsOf:(NSInteger)model;
- (NSString *)wordOf:(NSInteger)model;
// An older model stands in for the chosen one, whose download reads as an update; NO by default.
@property (nonatomic, readonly) BOOL update;
// Localized, for a choice with some of its parts on the iPhone: which are missing. Nil by default.
@property (nonatomic, readonly) NSString *partly;
// What keeps the feature from running on this iPhone, nil by default.
@property (nonatomic, readonly) NSString *missing;
@property (nonatomic, readonly) NSString *downloadTitle;
// Starts with `failure`, what the last try failed on, or nothing.
- (NSString *)downloadMessageAfter:(NSString *)failure;
@property (nonatomic, readonly) NSString *switchMessage;   // another model chosen while one comes in
// The chosen model's removal and that of the others: the button, and its question.
@property (nonatomic, readonly) NSString *removeName, *removeTitle, *removeMessage;
@property (nonatomic, readonly) NSString *othersName, *othersTitle, *othersMessage;
// Before the chosen model is removed.
- (void)willRemove;
@end
