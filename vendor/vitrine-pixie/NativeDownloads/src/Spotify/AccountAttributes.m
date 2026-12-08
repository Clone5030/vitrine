#import "AccountAttributes.h"
#import "WireProto.h"

static BOOL validAttributeValue(NSData *data) {
    NSArray<NSDictionary *> *fields = SAPProtoFields(data);
    BOOL hasValue = NO;
    for (NSDictionary *field in fields) {
        unsigned number = [field[@"number"] unsignedIntValue];
        if (number < 2 || number > 4) continue;
        if (hasValue) return NO;
        hasValue = YES;

        unsigned wire = [field[@"wire"] unsignedIntValue];
        if (number == 4) {
            if (wire != 2 || ![[NSString alloc] initWithData:field[@"value"] encoding:NSUTF8StringEncoding]) return NO;
        } else if (wire != 0 || (number == 2 && [field[@"value"] unsignedLongLongValue] > 1)) {
            return NO;
        }
    }
    return hasValue;
}

static BOOL validMapEntry(NSData *data) {
    NSArray<NSDictionary *> *fields = SAPProtoFields(data);
    NSData *key = nil;
    NSData *value = nil;
    for (NSDictionary *field in fields) {
        unsigned number = [field[@"number"] unsignedIntValue];
        if (number != 1 && number != 2) continue;
        if ([field[@"wire"] unsignedIntValue] != 2) return NO;
        if (number == 1) {
            if (key) return NO;
            key = field[@"value"];
        } else {
            if (value) return NO;
            value = field[@"value"];
        }
    }
    if (!key || !value) return NO;
    NSString *name = [[NSString alloc] initWithData:key encoding:NSUTF8StringEncoding];
    return name.length && validAttributeValue(value);
}

NSArray<NSDictionary *> *SAPDecodeAccountAttributes(NSData *data) {
    NSArray<NSDictionary *> *fields = SAPProtoFields(data);
    BOOL hasEntry = NO;
    for (NSDictionary *field in fields) {
        if ([field[@"number"] unsignedIntValue] != 1) continue;
        if ([field[@"wire"] unsignedIntValue] != 2 || !validMapEntry(field[@"value"])) return nil;
        hasEntry = YES;
    }
    return hasEntry ? fields : nil;
}
