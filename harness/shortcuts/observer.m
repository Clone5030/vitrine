// A stand-in for LiveActivity.x's SGShortcut observer, registered the same way (no queue, the reply read out
// of userInfo and checked as it is there), answering from a script instead of Spotify's player.
#import <Foundation/Foundation.h>
#import "observer.h"

NSInteger SGHarnessPosts;
NSString *SGHarnessLastAction;
NSInteger SGHarnessCardWaits;
NSString *SGHarnessCardDone;

void SGHarnessObserve(NSInteger waitPosts) {
    // The card's two, by names of their own; the first post of each finds no player.
    for (NSString *name in @[@"SGLiveActivityPlay", @"SGLiveActivityAction"]) {
        __block NSInteger posts = 0;
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (!NSThread.isMainThread) exit(1);
            SGHarnessPosts++;
            SGHarnessLastAction = note.object;
            if (++posts < 2 || SGHarnessCardWaits-- > 0) return;
            SGHarnessCardDone = [SGHarnessCardDone ?: @"" stringByAppendingString:note.object];
            ((NSMutableDictionary *)note.userInfo[@"reply"])[@"said"] = @"";
        }];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:@"SGShortcut" object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSMutableDictionary *reply = note.userInfo[@"reply"];
        if (!NSThread.isMainThread || ![note.object isKindOfClass:NSString.class] || ![reply isKindOfClass:NSMutableDictionary.class]) {
            NSLog(@"FAIL: posted off the main thread or without a mutable reply");
            exit(1);
        }
        NSString *action = note.object;
        SGHarnessPosts++;
        SGHarnessLastAction = action;
        static NSInteger total;
        // The player not up for the first posts: no answer, as runShortcut gives none without a track.
        if (++total <= waitPosts ||[action isEqualToString:@"previous"]) return;
        // A DJ that looks for songs through its first posts, each with the same id.
        if ([action hasPrefix:@"dj:"]) {
            static NSString *asked;
            static NSInteger looks;
            if (![action isEqualToString:asked]) looks = 0;
            asked = action;
            if (++looks < 40) return;
        }
        if ([action isEqualToString:@"sing:on"]) reply[@"failed"] = @"Karaoke needs its voice model.";
        else reply[@"said"] = [action isEqualToString:@"like"] ? @"Added Song to Liked Songs." : @"";
    }];
}
