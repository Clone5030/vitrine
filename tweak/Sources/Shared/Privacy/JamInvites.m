#import "Privacy.h"
#import "Shared/AdBlock/Protobuf.h"

// BroadCastStatusUpdate: 1 is the status of one device, 2 those of the others. In a DeviceBroadCastStatus 2 is
// the state (0 unknown, 1 unavailable, 2 on, 3 off), 5 the token for the local network and 6 the one for Bluetooth.
enum { kState = 2, kNetworkToken = 5, kBluetoothToken = 6 };
enum { kOn = 2, kOff = 3 };

static NSData *statusOff(NSData *status) {
    NSMutableArray<SGPBField *> *fields = SGPBParse(status);
    SGPBField *state = SGPBFirst(fields, kState);
    if (state.varint != kOn) return nil;
    state.varint = kOff;
    // Spotify reports a status that is off and still has a token as an error.
    NSIndexSet *tokens = [fields indexesOfObjectsPassingTest:^BOOL(SGPBField *field, NSUInteger at, BOOL *stop) {
        return field.number == kNetworkToken || field.number == kBluetoothToken;
    }];
    [fields removeObjectsAtIndexes:tokens];
    return SGPBSerialize(fields);
}

NSData *SGJamInvitesOff(NSData *update) {
    NSMutableArray<SGPBField *> *fields = SGPBParse(update);
    BOOL changed = NO;
    for (SGPBField *field in fields) {
        if (field.wire != 2 || (field.number != 1 && field.number != 2)) continue;
        NSData *off = statusOff(field.payload);
        if (!off) continue;
        field.payload = off;
        changed = YES;
    }
    return changed ? SGPBSerialize(fields) : update;
}
