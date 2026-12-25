#import "Protobuf.h"

@implementation SGPBField
@end

static BOOL readVarint(const uint8_t *bytes, NSUInteger length, NSUInteger *at, uint64_t *out) {
    uint64_t value = 0;
    for (int shift = 0; *at < length && shift < 64; shift += 7) {
        uint8_t byte = bytes[(*at)++];
        value |= (uint64_t)(byte & 0x7f) << shift;
        if (!(byte & 0x80)) {
            *out = value;
            return YES;
        }
    }
    return NO;
}

void SGPBAppendVarint(NSMutableData *data, uint64_t value) {
    uint8_t buf[10];
    NSUInteger n = 0;
    while (value >= 0x80) {
        buf[n++] = (value & 0x7f) | 0x80;
        value >>= 7;
    }
    buf[n++] = value;
    [data appendBytes:buf length:n];
}

BOOL SGPBNext(const uint8_t *bytes, NSUInteger length, NSUInteger *at, SGPBSpan *field) {
    uint64_t key, value;
    if (!readVarint(bytes, length, at, &key) || !(key >> 3)) return NO;
    *field = (SGPBSpan){.number = (uint32_t)(key >> 3), .wire = key & 7};
    switch (field->wire) {
        case 0:
            return readVarint(bytes, length, at, &field->varint);
        case 1: case 5:
            value = field->wire == 1 ? 8 : 4;
            break;
        case 2:
            if (!readVarint(bytes, length, at, &value)) return NO;
            break;
        default:
            return NO;
    }
    // Against what is left rather than added to `at`: a length near 2^64 wraps the sum.
    if (value > length - *at) return NO;
    field->bytes = bytes + *at;
    field->length = (NSUInteger)value;
    *at += field->length;
    return YES;
}

NSMutableArray<SGPBField *> *SGPBParse(NSData *data) {
    const uint8_t *bytes = data.bytes;
    NSUInteger length = data.length, at = 0;
    NSMutableArray<SGPBField *> *fields = [NSMutableArray array];
    while (at < length) {
        SGPBSpan span;
        if (!SGPBNext(bytes, length, &at, &span)) return nil;
        SGPBField *field = [SGPBField new];
        field.number = span.number;
        field.wire = span.wire;
        if (span.wire == 0) field.varint = span.varint;
        else field.payload = [NSData dataWithBytes:span.bytes length:span.length];
        [fields addObject:field];
    }
    return fields;
}

NSData *SGPBSerialize(NSArray<SGPBField *> *fields) {
    NSMutableData *data = [NSMutableData data];
    for (SGPBField *field in fields) {
        SGPBAppendVarint(data, ((uint64_t)field.number << 3) | field.wire);
        if (field.wire == 0) {
            SGPBAppendVarint(data, field.varint);
            continue;
        }
        if (field.wire == 2) SGPBAppendVarint(data, field.payload.length);
        [data appendData:field.payload];
    }
    return data;
}

SGPBField *SGPBFirst(NSArray<SGPBField *> *fields, uint32_t number) {
    for (SGPBField *field in fields) {
        if (field.number == number) return field;
    }
    return nil;
}

SGPBField *SGPBVarint(uint32_t number, uint64_t value) {
    SGPBField *field = [SGPBField new];
    field.number = number;
    field.varint = value;
    return field;
}

SGPBField *SGPBBytes(uint32_t number, NSData *payload) {
    SGPBField *field = [SGPBField new];
    field.number = number;
    field.wire = 2;
    field.payload = payload ?: [NSData data];
    return field;
}

SGPBField *SGPBString(uint32_t number, NSString *text) {
    return SGPBBytes(number, [text dataUsingEncoding:NSUTF8StringEncoding]);
}

NSString *SGPBText(SGPBField *field) {
    if (!field || field.wire != 2) return nil;
    return [[NSString alloc] initWithData:field.payload encoding:NSUTF8StringEncoding];
}

NSData *SGPBEdit(NSData *message, NSArray<NSNumber *> *path, NSData *(^edit)(NSData *inner)) {
    if (!path.count) return edit(message);
    NSMutableArray<SGPBField *> *fields = SGPBParse(message);
    SGPBField *field = SGPBFirst(fields, path.firstObject.unsignedIntValue);
    if (!field || field.wire != 2) return nil;
    NSData *inner = SGPBEdit(field.payload, [path subarrayWithRange:NSMakeRange(1, path.count - 1)], edit);
    if (!inner) return nil;
    field.payload = inner;
    return SGPBSerialize(fields);
}
