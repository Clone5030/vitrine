#import "SGPinOrder.h"
#import "Shared/AdBlock/Protobuf.h"

@implementation SGPin
@end

// YourLibraryRequestHeader (field 1 of the request).
enum { kLower = 10, kSkip = 11, kText = 13, kFilters = 14, kFolder = 16, kTag = 24, kIgnorePins = 26, kCurated = 29, kUpper = 37 };

SGPinList SGPinListOf(NSData *request) {
    NSArray *header = SGPBParse(SGPBFirst(SGPBParse(request), 1).payload);
    if (!header.count || SGPBFirst(header, kLower) || SGPBFirst(header, kUpper) || SGPBFirst(header, kSkip).varint || SGPBFirst(header, kFolder).varint
        || SGPBFirst(header, kText).payload.length || SGPBFirst(header, kIgnorePins).varint) return SGPinListOther;
    BOOL filtered = SGPBFirst(header, kFilters).payload.length || SGPBFirst(header, kTag).payload.length || SGPBFirst(header, kCurated).payload.length;
    return filtered ? SGPinListFiltered : SGPinListWhole;
}

NSArray<NSString *> *SGPinOrderOf(NSArray<NSString *> *stored, NSArray<NSString *> *spotifys) {
    NSMutableArray *first = [NSMutableArray array], *known = [NSMutableArray array], *last = [NSMutableArray array];
    for (NSString *uri in stored) if ([spotifys containsObject:uri]) [known addObject:uri];
    BOOL below = NO;
    for (NSString *uri in spotifys) {
        if ([known containsObject:uri]) below = YES;
        else [below ? last : first addObject:uri];
    }
    return [[first arrayByAddingObjectsFromArray:known] arrayByAddingObjectsFromArray:last];
}

NSArray<NSString *> *SGPinOrderMoved(NSArray<NSString *> *order, NSArray<NSString *> *shown, NSString *uri) {
    NSUInteger at = [shown indexOfObject:uri];
    if (at == NSNotFound || shown.count < 2) return order;
    NSMutableArray *moved = [order mutableCopy];
    [moved removeObject:uri];
    // A pin the order does not know yet goes under the one it is shown under.
    for (NSUInteger i = 0; i < shown.count; i++) {
        if (i == at || [moved containsObject:shown[i]]) continue;
        NSUInteger above = i;
        while (above > 0 && above - 1 == at) above--;
        [moved insertObject:shown[i] atIndex:above ? [moved indexOfObject:shown[above - 1]] + 1 : 0];
    }
    NSUInteger beside = [moved indexOfObject:at ? shown[at - 1] : shown[1]];
    [moved insertObject:uri atIndex:at ? beside + 1 : beside];
    return moved;
}

// YourLibraryDecoratedEntity 1 entity_info: 2 name, 3 uri, 7 pinned.
static NSArray<SGPBField *> *infoOf(SGPBField *entity) { return SGPBParse(SGPBFirst(SGPBParse(entity.payload), 1).payload); }

NSData *SGPinOrderAnswer(NSData *answer, NSArray<NSString *> *stored, NSArray<SGPin *> **pins, BOOL *whole) {
    *pins = @[];
    *whole = NO;
    NSMutableArray<SGPBField *> *fields = SGPBParse(answer);
    if (!fields) return nil;
    // YourLibraryResponse: 1 header, 2 entity, 3 pinned_entity, where the pins are when they were asked for apart.
    uint32_t number = SGPBFirst(fields, 3) ? 3 : 2;
    NSMutableArray<NSNumber *> *places = [NSMutableArray array];
    NSMutableDictionary<NSString *, SGPBField *> *entities = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, SGPin *> *byURI = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *spotifys = [NSMutableArray array];
    for (NSUInteger i = 0; i < fields.count; i++) {
        if (fields[i].number != number) continue;
        NSArray<SGPBField *> *info = infoOf(fields[i]);
        if (number == 2 && !SGPBFirst(info, 7).varint) break;
        SGPin *pin = [SGPin new];
        pin.uri = SGPBText(SGPBFirst(info, 3));
        pin.name = SGPBText(SGPBFirst(info, 2)) ?: @"";
        if (!pin.uri || byURI[pin.uri]) return nil;
        [places addObject:@(i)];
        [spotifys addObject:pin.uri];
        entities[pin.uri] = fields[i];
        byURI[pin.uri] = pin;
    }
    // YourLibraryResponseHeader: 12 is_loading, 18 pin_count.
    NSArray<SGPBField *> *header = SGPBParse(SGPBFirst(fields, 1).payload);
    *whole = !SGPBFirst(header, 12).varint && SGPBFirst(header, 18).varint == spotifys.count;
    NSArray<NSString *> *order = SGPinOrderOf(stored, spotifys);
    NSMutableArray<SGPin *> *shown = [NSMutableArray array];
    for (NSString *uri in order) [shown addObject:byURI[uri]];
    *pins = shown;
    if ([order isEqualToArray:spotifys]) return nil;
    for (NSUInteger i = 0; i < order.count; i++) fields[places[i].unsignedIntegerValue] = entities[order[i]];
    return SGPBSerialize(fields);
}
