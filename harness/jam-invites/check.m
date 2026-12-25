// Checks Keep Jam auto-invite off (Shared/Privacy/JamInvites.m) on the Mac, on status updates built here.
//
//     ./build.sh
//
// Every line prints ok or FAIL; the exit status is the number of failures.
#import "Privacy.h"
#import "Shared/AdBlock/Protobuf.h"

static int failures;

static void check(BOOL ok, const char *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    failures += !ok;
}

static NSData *status(uint64_t state, BOOL tokens) {
    NSMutableArray *fields = [NSMutableArray arrayWithObjects:SGPBVarint(1, 1700000000000), SGPBVarint(2, state), SGPBString(3, @"device"), nil];
    if (tokens) {
        [fields addObject:SGPBBytes(5, SGPBSerialize(@[SGPBString(1, @"network")]))];
        [fields addObject:SGPBBytes(6, SGPBSerialize(@[SGPBString(1, @"bluetooth")]))];
    }
    [fields addObjectsFromArray:@[SGPBVarint(8, 3), SGPBString(9, @"Phone")]];
    return SGPBSerialize(fields);
}

static NSData *update(NSArray<NSData *> *statuses) {
    NSMutableArray *fields = [NSMutableArray array];
    for (NSData *one in statuses) [fields addObject:SGPBBytes(fields.count ? 2 : 1, one)];
    return SGPBSerialize(fields);
}

int main(void) {
    @autoreleasepool {
        check([SGJamInvitesOff(update(@[status(2, YES)])) isEqual:update(@[status(3, NO)])],
              "on becomes off without its tokens, the rest stays");
        check([SGJamInvitesOff(update(@[status(3, NO), status(2, YES), status(2, YES)])) isEqual:update(@[status(3, NO), status(3, NO), status(3, NO)])],
              "every other device's status too");
        for (uint64_t state = 0; state < 4; state++) {
            if (state == 2) continue;
            NSData *same = update(@[status(state, YES)]);
            check(SGJamInvitesOff(same) == same, "a status that is not on comes back as it was");
        }
        NSData *empty = [NSData data], *text = [@"not a message" dataUsingEncoding:NSUTF8StringEncoding];
        check(SGJamInvitesOff(empty) == empty, "an empty update comes back as it was");
        check(SGJamInvitesOff(text) == text, "bytes that are no message come back as they were");
    }
    return failures;
}
