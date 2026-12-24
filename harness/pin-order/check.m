#import "Shared/AdBlock/Protobuf.h"
#import "Shared/PinOrder/SGPinOrder.h"

static int failed;
static void check(NSString *rule, BOOL ok) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", rule.UTF8String);
    if (!ok) failed++;
}

static NSArray *w(NSString *words) { return words.length ? [words componentsSeparatedByString:@" "] : @[]; }
static BOOL is(NSArray *got, NSString *words) {
    BOOL same = [got isEqualToArray:w(words)];
    if (!same) printf("     got %s, not %s\n", [got componentsJoinedByString:@" "].UTF8String, words.UTF8String);
    return same;
}

static SGPBField *entity(uint32_t number, NSString *uri, BOOL pinned) {
    NSMutableArray *info = [@[SGPBString(2, [uri.uppercaseString stringByAppendingString:@" name"]), SGPBString(3, uri), SGPBVarint(11, 1700000000 + uri.hash % 1000)] mutableCopy];
    if (pinned) [info insertObject:SGPBVarint(7, 1) atIndex:2];
    return SGPBBytes(number, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(info)), SGPBBytes(4, SGPBSerialize(@[SGPBString(1, @"someone")]))]));
}
static NSData *answer(NSArray *pins, uint64_t count, BOOL loading, NSArray *others, uint32_t number) {
    NSMutableArray *header = [@[SGPBVarint(17, pins.count + others.count), SGPBVarint(19, 20)] mutableCopy];
    if (count) [header addObject:SGPBVarint(18, count)];
    if (loading) [header addObject:SGPBVarint(12, 1)];
    NSMutableArray *fields = [NSMutableArray arrayWithObject:SGPBBytes(1, SGPBSerialize(header))];
    for (NSString *uri in pins) [fields addObject:entity(number, uri, YES)];
    for (NSString *uri in others) [fields addObject:entity(2, uri, NO)];
    [fields addObject:SGPBVarint(98, 200)];
    return SGPBSerialize(fields);
}
static NSArray *urisIn(NSData *data) {
    NSMutableArray *uris = [NSMutableArray array];
    for (SGPBField *field in SGPBParse(data)) if (field.number == 2 || field.number == 3) [uris addObject:SGPBText(SGPBFirst(SGPBParse(SGPBFirst(SGPBParse(field.payload), 1).payload), 3))];
    return uris;
}
static NSData *request(NSArray *header) { return SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(header)), SGPBVarint(5, 100)]); }

int main(void) {
    @autoreleasepool {
        // The header Spotify 9.2.10 sends for the whole library: length 200, no filter, a sort order.
        const uint8_t playlists[] = {0x0a, 0x01, 0x02}, sort[] = {0x08, 0x06};
        SGPBField *length = SGPBVarint(12, 200), *none = SGPBBytes(14, NSData.data), *order = SGPBBytes(15, [NSData dataWithBytes:sort length:2]);
        check(@"the whole library", SGPinListOf(request(@[length, none, order])) == SGPinListWhole);
        check(@"a filter shows some of the pins", SGPinListOf(request(@[length, SGPBBytes(14, [NSData dataWithBytes:playlists length:3]), order])) == SGPinListFiltered);
        check(@"a later stretch, a search, a folder and a list without pins are left alone",
              SGPinListOf(request(@[SGPBVarint(11, 200), length, none])) == SGPinListOther && SGPinListOf(request(@[length, SGPBString(13, @"a")])) == SGPinListOther
              && SGPinListOf(request(@[length, SGPBVarint(16, 7)])) == SGPinListOther && SGPinListOf(request(@[length, SGPBVarint(26, 1)])) == SGPinListOther);

        check(@"no order stored: Spotify's", is(SGPinOrderOf(nil, w(@"a b c")), @"a b c"));
        check(@"the stored order", is(SGPinOrderOf(w(@"c a b"), w(@"a b c")), @"c a b"));
        check(@"a new pin Spotify puts first goes first", is(SGPinOrderOf(w(@"c a b"), w(@"n a b c")), @"n c a b"));
        check(@"a new pin Spotify puts last goes last", is(SGPinOrderOf(w(@"c a b"), w(@"a b c n")), @"c a b n"));
        check(@"two new pins keep Spotify's order", is(SGPinOrderOf(w(@"b a"), w(@"m n a b o p")), @"m n b a o p"));
        check(@"a pin taken away is gone", is(SGPinOrderOf(w(@"c a b"), w(@"b c")), @"c b"));
        check(@"no pin is left out or doubled", is(SGPinOrderOf(w(@"x y z"), w(@"a b")), @"a b"));

        check(@"moved in the whole list", is(SGPinOrderMoved(w(@"a b c d"), w(@"b c a d"), @"a"), @"b c a d"));
        check(@"moved to the start", is(SGPinOrderMoved(w(@"a b c d"), w(@"d a b c"), @"d"), @"d a b c"));
        check(@"moved in a filtered list: the hidden pins stay", is(SGPinOrderMoved(w(@"a X b Y c"), w(@"b c a"), @"a"), @"X b Y c a"));
        check(@"moved to the start of a filtered list", is(SGPinOrderMoved(w(@"X a b Y c"), w(@"c a b"), @"c"), @"X c a b Y"));

        check(@"moved while the order does not know a pin shown: the hidden pins stay", is(SGPinOrderMoved(w(@"a X b Y c"), w(@"n c a b"), @"c"), @"n c a X b Y"));
        check(@"an unknown pin right under the moved one", is(SGPinOrderMoved(w(@"a X b"), w(@"a b n"), @"b"), @"a b n X"));
        check(@"the unknown pin itself is moved", is(SGPinOrderMoved(w(@"a X b"), w(@"a n b"), @"n"), @"a n X b"));
        check(@"the first move of all", is(SGPinOrderMoved(@[], w(@"b c a"), @"a"), @"b c a"));

        NSArray<SGPin *> *pins;
        BOOL whole;
        NSData *spotifys = answer(w(@"a b c"), 3, NO, w(@"p q"), 2);
        NSData *ours = SGPinOrderAnswer(spotifys, w(@"c a b"), &pins, &whole);
        check(@"the answer's pins are moved, the rest is not", is(urisIn(ours), @"c a b p q"));
        check(@"the pins as they are shown, with their names", whole && is([pins valueForKey:@"uri"], @"c a b") && [pins[0].name isEqualToString:@"C name"]);
        NSCountedSet *before = [NSCountedSet set], *after = [NSCountedSet set];
        for (SGPBField *field in SGPBParse(spotifys)) [before addObject:SGPBSerialize(@[field])];
        for (SGPBField *field in SGPBParse(ours)) [after addObject:SGPBSerialize(@[field])];
        check(@"every field comes back once, its bytes as they were", ours.length == spotifys.length && [before isEqual:after]);
        check(@"an answer already in order is passed on as it is", !SGPinOrderAnswer(spotifys, w(@"a b c"), &pins, &whole) && pins.count == 3 && whole);
        check(@"pins asked for apart", is(urisIn(SGPinOrderAnswer(answer(w(@"a b c"), 3, NO, w(@"p q"), 3), w(@"b c a"), &pins, &whole)), @"b c a p q"));
        SGPinOrderAnswer(answer(w(@"a b"), 3, NO, w(@"p"), 2), nil, &pins, &whole);
        check(@"fewer pins than Spotify counts is not the whole", !whole);
        SGPinOrderAnswer(answer(w(@"a b"), 2, YES, w(@"p"), 2), nil, &pins, &whole);
        check(@"a library that still loads is not the whole", !whole);
        check(@"no pins, and bytes that are no answer", !SGPinOrderAnswer(answer(@[], 0, NO, w(@"p q"), 2), w(@"q p"), &pins, &whole) && !pins.count
              && !SGPinOrderAnswer([NSData dataWithBytes:"\xff\xff\xff" length:3], w(@"a"), &pins, &whole) && !whole);
    }
    printf("%d failed\n", failed);
    return failed;
}
