#import "SGExtendedMetadata.h"

// BatchedEntityRequest.entity_request, EntityRequest.entity_uri and .query, ExtensionQuery.extension_kind.
enum { kRequestEntity = 2, kEntityURI = 1, kEntityQuery = 2, kQueryKind = 1 };
// BatchedExtensionResponse.extended_metadata; EntityExtensionDataArray.header, .extension_kind and
// .extension_data; its header's provider_error_status.
enum { kReplyArrays = 2, kArrayHeader = 1, kArrayKind = 2, kArrayData = 3, kArrayStatus = 1 };
// EntityExtensionData.header, .entity_uri and .extension_data; its header's status_code; Any.value.
enum { kDataHeader = 1, kDataURI = 2, kDataAny = 3, kDataStatus = 1, kAnyValue = 2 };

NSData *SGMetadataRequest(NSArray<NSString *> *uris, NSArray<NSNumber *> *kinds) {
    NSMutableArray<SGPBField *> *entities = [NSMutableArray array];
    for (NSString *uri in uris) {
        NSMutableArray<SGPBField *> *entity = [NSMutableArray arrayWithObject:SGPBString(kEntityURI, uri)];
        for (NSNumber *kind in kinds) {
            [entity addObject:SGPBBytes(kEntityQuery, SGPBSerialize(@[SGPBVarint(kQueryKind, kind.unsignedLongLongValue)]))];
        }
        [entities addObject:SGPBBytes(kRequestEntity, SGPBSerialize(entity))];
    }
    return SGPBSerialize(entities);
}

static NSArray<SGPBField *> *messageIn(NSArray<SGPBField *> *fields, uint32_t number) {
    return SGPBParse(SGPBFirst(fields, number).payload);
}

NSInteger SGMetadataStatus(NSData *reply) {
    NSArray<SGPBField *> *array = messageIn(SGPBParse(reply), kReplyArrays);
    SGPBField *provider = SGPBFirst(messageIn(array, kArrayHeader), kArrayStatus);
    if (provider && provider.varint != 200) return (NSInteger)provider.varint;
    return (NSInteger)SGPBFirst(messageIn(messageIn(array, kArrayData), kDataHeader), kDataStatus).varint;
}

void SGMetadataEach(NSData *reply, void (^use)(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message)) {
    for (SGPBField *arrayField in SGPBParse(reply)) {
        if (arrayField.number != kReplyArrays || arrayField.wire != 2) continue;
        NSArray<SGPBField *> *array = SGPBParse(arrayField.payload);
        // A provider's status may be missing, but not other than 200 when it is there.
        SGPBField *provider = SGPBFirst(messageIn(array, kArrayHeader), kArrayStatus);
        if (provider && provider.varint != 200) continue;
        for (SGPBField *dataField in array) {
            if (dataField.number != kArrayData || dataField.wire != 2) continue;
            NSArray<SGPBField *> *data = SGPBParse(dataField.payload);
            NSString *uri = SGPBText(SGPBFirst(data, kDataURI));
            // proto3 leaves a 0 off the wire, so a missing status reads 0.
            if (!uri || SGPBFirst(messageIn(data, kDataHeader), kDataStatus).varint != 200) continue;
            SGPBField *value = SGPBFirst(messageIn(data, kDataAny), kAnyValue);
            NSArray<SGPBField *> *message = value ? SGPBParse(value.payload) : nil;
            if (message) use(uri, SGPBFirst(array, kArrayKind).varint, message);
        }
    }
}

NSString *SGMetadataURI(NSString *type, NSData *identifier) {
    if (identifier.length != 16) return nil;
    static const char digits[] = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    uint8_t number[16];
    [identifier getBytes:number length:sizeof number];
    char text[23] = {0};
    for (int at = 21; at >= 0; at--) {   // the number divided by 62, for each digit from the last
        unsigned rest = 0;
        for (int i = 0; i < 16; i++) {
            rest = rest << 8 | number[i];
            number[i] = (uint8_t)(rest / 62);
            rest %= 62;
        }
        text[at] = digits[rest];
    }
    return [NSString stringWithFormat:@"spotify:%@:%s", type, text];
}
