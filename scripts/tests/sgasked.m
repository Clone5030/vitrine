// clang -fobjc-arc -framework Foundation -DSG_ASK_AGAIN=0.2 -I tweak/Sources scripts/tests/sgasked.m tweak/Sources/Core/SGAsked.m -o /tmp/sgasked && /tmp/sgasked
#include <assert.h>
#import "Core/SGAsked.h"

typedef void (^Answer)(id value, BOOL answered);
static char kKey;
static NSMutableArray<Answer> *sOut;   // the requests that are out
static int sArrived;

static void askFor(id page, NSString *album) {
    SGAsk(page, &kKey, album, ^(Answer answer) { [sOut addObject:answer]; }, ^(SGAsked *asked) { sArrived++; });
}

static void runMain(NSTimeInterval seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

int main(void) {
    @autoreleasepool {
        sOut = [NSMutableArray array];
        id page = [NSObject new];
        assert(!SGAskedOn(page, &kKey));

        // Asked once, however often the page is laid out.
        askFor(page, @"A"); askFor(page, @"A");
        assert(sOut.count == 1 && SGAskedOn(page, &kKey).state == SGAskedWaiting);

        // The page shows another album: the answer for the first is dropped, whenever it comes.
        askFor(page, @"B");
        sOut[0](@"note of A", YES);
        assert(sArrived == 0 && !SGAskedOn(page, &kKey).value);
        sOut[1](@"note of B", YES);
        assert(sArrived == 1 && [SGAskedOn(page, &kKey).value isEqual:@"note of B"]);
        sOut[1](@"again", YES); sOut[0](@"note of A", YES);
        assert(sArrived == 1 && [SGAskedOn(page, &kKey).value isEqual:@"note of B"]);
        askFor(page, @"B");
        assert(sOut.count == 2);

        // There is none, which is an answer and not asked again.
        askFor(page, @"C");
        sOut[2](nil, YES);
        assert(sArrived == 2 && SGAskedOn(page, &kKey).state == SGAskedAnswered && !SGAskedOn(page, &kKey).value);
        runMain(0.25);
        askFor(page, @"C");
        assert(sOut.count == 3);

        // A failure is told, keeps no value, and is asked again after a while, not at the next layout.
        askFor(page, @"D");
        sOut[3](@"half", NO);
        assert(sArrived == 3 && SGAskedOn(page, &kKey).state == SGAskedFailed && !SGAskedOn(page, &kKey).value);
        askFor(page, @"D");
        assert(sOut.count == 4);
        runMain(0.25);
        askFor(page, @"D");
        assert(sOut.count == 5);

        // An answer from another thread arrives on the main one.
        Answer last = sOut[4];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ last(@"note of D", YES); });
        runMain(0.25);
        assert(sArrived == 4 && [SGAskedOn(page, &kKey).value isEqual:@"note of D"]);

        // An answer already known arrives in the call.
        __block BOOL inCall = NO;
        SGAsk(page, &kKey, @"E", ^(Answer answer) { answer(@"note of E", YES); }, ^(SGAsked *asked) { inCall = [asked.value isEqual:@"note of E"]; });
        assert(inCall);

        // The page is gone.
        @autoreleasepool { askFor([NSObject new], @"F"); }
        sOut.lastObject(@"note of F", YES);
        assert(sArrived == 4);
    }
    return 0;
}
