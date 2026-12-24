#import <Foundation/Foundation.h>

// How many times the stand-in was asked since the count was last reset.
extern NSInteger SGHarnessPosts;
extern NSString *SGHarnessLastAction;
// The card's posts still to be left unanswered, and the actions answered, one after the other.
extern NSInteger SGHarnessCardWaits;
extern NSString *SGHarnessCardDone;
// Registers the stand-in, which leaves the first `waitPosts` posts unanswered and never answers previous.
void SGHarnessObserve(NSInteger waitPosts);
