#import "SGAsked.h"
#import <objc/runtime.h>

#ifndef SG_ASK_AGAIN
#define SG_ASK_AGAIN 30
#endif

@interface SGAsked ()
@property (nonatomic, copy) id question;
@property (nonatomic) SGAskedState state;
@property (nonatomic, strong) id value;
@property (nonatomic) NSTimeInterval failedAt;
@end
@implementation SGAsked
@end

SGAsked *SGAskedOn(id owner, const void *key) {
    return owner ? objc_getAssociatedObject(owner, key) : nil;
}

void SGAsk(id owner, const void *key, id<NSCopying, NSObject> question, void (^ask)(void (^answer)(id value, BOOL answered)), void (^arrived)(SGAsked *asked)) {
    if (!owner) return;
    SGAsked *last = SGAskedOn(owner, key);
    if (last && [last.question isEqual:question]
        && (last.state != SGAskedFailed || NSProcessInfo.processInfo.systemUptime - last.failedAt < SG_ASK_AGAIN)) return;
    SGAsked *asked = [SGAsked new];
    asked.question = question;
    objc_setAssociatedObject(owner, key, asked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak id weakOwner = owner;
    __weak SGAsked *weakAsked = asked;
    void (^take)(id, BOOL) = ^(id value, BOOL answered) {
        SGAsked *now = weakAsked;
        if (!now || SGAskedOn(weakOwner, key) != now || now.state != SGAskedWaiting) return;
        now.state = answered ? SGAskedAnswered : SGAskedFailed;
        now.value = answered ? value : nil;
        now.failedAt = NSProcessInfo.processInfo.systemUptime;
        arrived(now);
    };
    ask(^(id value, BOOL answered) {
        if (NSThread.isMainThread) take(value, answered);
        else dispatch_async(dispatch_get_main_queue(), ^{ take(value, answered); });
    });
}
