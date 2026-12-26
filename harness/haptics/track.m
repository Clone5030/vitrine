// The pure steps of Native iOS Music Haptics (Shared/Haptics/SGHapticTrack.m) on the Mac: the ISRC check,
// TRACK_V4 replies built by hand (a good one, one for another URI, one whose entity is not 200, one cut short,
// one from a provider that failed, one with no ISRC), Apple's catalog songs matched and each rejection,
// and the play counts of several tracks (Shared/SpotifyMetadata).
//     ./build.sh
#import "Shared/Haptics/SGHapticTrack.h"
#import "Shared/SpotifyMetadata/SGExtendedMetadata.h"
#import "Shared/SpotifyMetadata/SGPlayCounts.h"
#import "Shared/SpotifyMetadata/SGShowCover.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "  ok  " : "FAILED", what.UTF8String);
}

static NSData *message(NSArray<SGPBField *> *fields) {
    return SGPBSerialize(fields);
}

// A BatchedExtensionResponse with one array of one entry, as Spotify 9.1.78 sends it.
static NSData *reply(NSString *uri, uint64_t entityStatus, NSString *isrc, NSNumber *providerStatus) {
    NSMutableArray *externals = [NSMutableArray arrayWithObject:SGPBBytes(10, message(@[SGPBString(1, @"upc"), SGPBString(2, @"00602547288233")]))];
    if (isrc) [externals addObject:SGPBBytes(10, message(@[SGPBString(1, @"isrc"), SGPBString(2, isrc)]))];
    NSData *track = message([@[SGPBString(2, @"Song"), SGPBVarint(7, 215000)] arrayByAddingObjectsFromArray:externals]);
    NSData *any = message(@[SGPBString(1, @"type.googleapis.com/spotify.metadata.Track"), SGPBBytes(2, track)]);
    NSData *entry = message(@[SGPBBytes(1, message(@[SGPBVarint(1, entityStatus), SGPBString(2, @"etag")])), SGPBString(2, uri), SGPBBytes(3, any)]);
    NSMutableArray *array = [NSMutableArray array];
    if (providerStatus) [array addObject:SGPBBytes(1, message(@[SGPBVarint(1, providerStatus.unsignedLongLongValue)]))];
    [array addObjectsFromArray:@[SGPBVarint(2, 10), SGPBBytes(3, entry)]];
    return message(@[SGPBBytes(1, [NSData data]), SGPBBytes(2, message(array))]);
}

// One kind of thing said of several tracks: a name or a play count by URI.
static SGPBField *said(uint64_t kind, NSDictionary<NSString *, id> *byURI) {
    NSMutableArray *array = [NSMutableArray arrayWithObject:SGPBVarint(2, kind)];
    [byURI enumerateKeysAndObjectsUsingBlock:^(NSString *uri, id value, BOOL *stop) {
        SGPBField *inner = [value isKindOfClass:NSString.class] ? SGPBString(2, value) : SGPBVarint(3, [value unsignedLongLongValue]);
        [array addObject:SGPBBytes(3, message(@[SGPBBytes(1, message(@[SGPBVarint(1, 200)])), SGPBString(2, uri),
                                                SGPBBytes(3, message(@[SGPBBytes(2, message(@[inner]))]))]))];
    }];
    return SGPBBytes(2, message(array));
}

int main(void) {
    @autoreleasepool {
        NSString *uri = @"spotify:track:4uLU6hMCjMI75M1A2tKUQC";
        check([SGHapticISRC(@"usrc17607839") isEqualToString:@"USRC17607839"], @"an ISRC is uppercased");
        check([SGHapticISRC(@"GBAYE0601498") isEqualToString:@"GBAYE0601498"], @"letters in the registrant");
        check(!SGHapticISRC(@"USRC1760783") && !SGHapticISRC(@"USRC176078390"), @"11 or 13 characters are not one");
        check(!SGHapticISRC(@"1SRC17607839") && !SGHapticISRC(@"USRC1760783A") && !SGHapticISRC(@"US-C17607839"), @"a digit, letter or dash out of place is not one");
        check(!SGHapticISRC(nil) && !SGHapticISRC((id)@12), @"nil or a number is not one");
        check(SGHapticIsTrackURI(uri), @"a track URI");
        check(!SGHapticIsTrackURI(@"spotify:episode:4uLU6hMCjMI75M1A2tKUQC") && !SGHapticIsTrackURI(@"spotify:local:a:b:c:215")
              && !SGHapticIsTrackURI(@"spotify:track:4uLU6hMCjMI75M1A2tKUQ"), @"an episode, a local file or a short id is not");

        NSArray<SGPBField *> *request = SGPBParse(SGMetadataRequest(@[uri], @[@(SGMetadataTrack)]));
        NSArray<SGPBField *> *entity = SGPBParse(SGPBFirst(request, 2).payload);
        NSArray<SGPBField *> *query = SGPBParse(SGPBFirst(entity, 2).payload);
        check([SGPBText(SGPBFirst(entity, 1)) isEqualToString:uri] && SGPBFirst(query, 1).varint == 10, @"the request names the URI and TRACK_V4");

        BOOL answered;
        NSString *isrc = SGHapticISRCInReply(reply(uri, 200, @"usrc17607839", @200), uri, &answered);
        check([isrc isEqualToString:@"USRC17607839"] && answered, @"a good reply gives its ISRC");
        isrc = SGHapticISRCInReply(reply(uri, 200, @"USRC17607839", nil), uri, &answered);
        check([isrc isEqualToString:@"USRC17607839"] && answered, @"a reply without a provider status is taken");
        isrc = SGHapticISRCInReply(reply(@"spotify:track:0000000000000000000000", 200, @"USRC17607839", @200), uri, &answered);
        check(!isrc && !answered, @"a reply for another URI is not");
        isrc = SGHapticISRCInReply(reply(uri, 404, @"USRC17607839", @200), uri, &answered);
        check(!isrc && !answered, @"an entity status of 404 is not");
        isrc = SGHapticISRCInReply(reply(uri, 200, @"USRC17607839", @500), uri, &answered);
        check(!isrc && !answered, @"a provider status of 500 is not");
        NSData *whole = reply(uri, 200, @"USRC17607839", @200);
        isrc = SGHapticISRCInReply([whole subdataWithRange:NSMakeRange(0, whole.length - 5)], uri, &answered);
        check(!isrc && !answered, @"a reply cut short is not");
        isrc = SGHapticISRCInReply(reply(uri, 200, nil, @200), uri, &answered);
        check(!isrc && answered, @"a good reply with no ISRC is final");
        isrc = SGHapticISRCInReply(reply(uri, 200, @"USRC1760783", @200), uri, &answered);
        check(!isrc && answered, @"a malformed ISRC is none");
        isrc = SGHapticISRCInReply([NSData data], uri, &answered);
        check(!isrc && !answered, @"an empty reply is not");

        NSDictionary *(^song)(NSString *, id, id, id) = ^NSDictionary *(NSString *identifier, id code, id length, id haptics) {
            NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
            if (code) attributes[@"isrc"] = code;
            if (length) attributes[@"durationInMillis"] = length;
            if (haptics) attributes[@"hasHaptics"] = haptics;
            return @{@"id": identifier, @"type": @"songs", @"attributes": attributes};
        };
        NSString *code = @"USRC17607839";
        check([SGHapticSongIn(@[song(@"1440857781", code, @215400, @YES)], code, 215000) isEqualToString:@"1440857781"], @"the same ISRC, 0.4 s apart, with haptics");
        check([SGHapticSongIn(@[song(@"1", @"usrc17607839", @213001, @YES)], code, 215000) isEqualToString:@"1"], @"1.999 s apart and a lowercase ISRC still match");
        check(!SGHapticSongIn(@[song(@"1", code, @212999, @YES)], code, 215000), @"2.001 s apart does not");
        check(!SGHapticSongIn(@[song(@"1", @"USRC17607840", @215000, @YES)], code, 215000), @"another ISRC does not");
        check(!SGHapticSongIn(@[song(@"1", code, @215000, @NO)], code, 215000), @"no haptic track does not");
        check(!SGHapticSongIn(@[song(@"1", code, @215000, nil)], code, 215000), @"hasHaptics missing does not");
        check(!SGHapticSongIn(@[song(@"1", nil, @215000, @YES)], code, 215000), @"an ISRC missing does not");
        check(!SGHapticSongIn(@[song(@"1", code, nil, @YES)], code, 215000), @"a length missing does not");
        check(!SGHapticSongIn(@[song(@"1", code, @215000, @YES)], code, 0), @"Spotify's length unknown does not");
        check([SGHapticSongIn(@[song(@"live", code, @260000, @YES), song(@"studio", code, @215000, @YES)], code, 215000) isEqualToString:@"studio"],
              @"of two with the ISRC, the one of the right length");
        check(!SGHapticSongIn((id)@{}, code, 215000) && !SGHapticSongIn(@[@"x", @{}], code, 215000), @"anything but songs is passed over");

        NSArray<SGPBField *> *asked = SGPBParse(SGMetadataRequest(@[@"a", @"b"], @[@10, @185]));
        check(asked.count == 2 && SGPBParse(asked[1].payload).count == 3, @"two tracks, two kinds of each");
        NSDictionary *counts = SGPlayCountsIn(message(@[said(10, @{@"a": @"Espresso"}), said(185, @{@"a": @3294567486, @"b": @0, @"c": @7})]));
        check([counts isEqual:(@{@"a": @3294567486, @"c": @7})], @"counts by track, none for 0 or of another kind");
        check(SGPlayCountsIn([NSData data]).count == 0 && SGPlayCountsIn([@"junk" dataUsingEncoding:NSUTF8StringEncoding]).count == 0, @"no counts in nothing or in junk");

        NSData *(^replied)(uint64_t, NSData *) = ^NSData *(uint64_t provider, NSData *own) {
            NSData *entry = message(@[SGPBBytes(1, own), SGPBString(2, @"spotify:track:a")]);
            return message(@[SGPBBytes(2, message(@[SGPBBytes(1, message(@[SGPBVarint(1, provider)])), SGPBVarint(2, SGMetadataCanvas), SGPBBytes(3, entry)]))]);
        };
        NSData *(^header)(uint64_t) = ^NSData *(uint64_t status) { return message(@[SGPBVarint(1, status)]); };
        check(SGMetadataStatus(replied(200, header(404))) == 404 && SGMetadataStatus(replied(200, header(451))) == 451 && SGMetadataStatus(replied(200, header(200))) == 200,
              @"a song's own status");
        check(SGMetadataStatus(replied(503, header(200))) == 503, @"a provider that failed has the say");
        check(SGMetadataStatus(replied(200, [NSData data])) == 0 && SGMetadataStatus([NSData data]) == 0 && SGMetadataStatus(nil) == 0
              && SGMetadataStatus([@"junk" dataUsingEncoding:NSUTF8StringEncoding]) == 0, @"no status, nothing or junk");

        NSData *(^picture)(uint8_t, uint64_t) = ^NSData *(uint8_t digit, uint64_t width) {
            NSMutableData *file = [NSMutableData dataWithLength:20];
            memset(file.mutableBytes, digit, 20);
            return message(@[SGPBBytes(1, file), SGPBVarint(3, width * 2)]);
        };
        NSData *(^show)(uint64_t, NSData *) = ^NSData *(uint64_t kind, NSData *body) {
            NSData *entry = message(@[SGPBBytes(1, message(@[SGPBVarint(1, 200)])), SGPBString(2, @"spotify:show:a"), SGPBBytes(3, message(@[SGPBBytes(2, body)]))]);
            return message(@[SGPBBytes(2, message(@[SGPBVarint(2, kind), SGPBBytes(3, entry)]))]);
        };
        NSData *pictures = message(@[SGPBString(2, @"Show"), SGPBBytes(69, message(@[SGPBBytes(1, picture(0x11, 300)), SGPBBytes(1, picture(0xab, 640)), SGPBBytes(1, picture(0x22, 64))]))]);
        check([SGShowCoverIn(show(11, pictures)) isEqualToString:[@"" stringByPaddingToLength:40 withString:@"ab" startingAtIndex:0]], @"a show's widest cover");
        check(!SGShowCoverIn(show(10, pictures)) && !SGShowCoverIn(show(11, message(@[SGPBString(2, @"Show")]))) && !SGShowCoverIn([NSData data]), @"no cover of another kind, in a show without one or in nothing");

        NSArray<SGPBField *> *(^episode)(NSArray *) = ^(NSArray *images) { return @[SGPBString(2, @"Episode"), SGPBBytes(68, message(images))]; };
        check([SGEpisodeCoverIn(episode(@[SGPBBytes(1, picture(0x22, 64)), SGPBBytes(1, picture(0xab, 640)), SGPBBytes(1, picture(0x11, 300))])) hasPrefix:@"1111"], @"an episode's cover is the smallest that fills a row");
        check([SGEpisodeCoverIn(episode(@[SGPBBytes(1, picture(0x22, 64)), SGPBBytes(1, picture(0x11, 100))])) hasPrefix:@"1111"] && !SGEpisodeCoverIn(@[SGPBString(2, @"Episode")]), @"the widest where all are smaller, none without one");

        NSArray<SGPBField *> *track = @[SGPBString(2, @"Song"), SGPBBytes(3, message(@[SGPBString(2, @"Album"), SGPBBytes(17, message(@[SGPBBytes(1, picture(0x11, 300)), SGPBBytes(1, picture(0xab, 640))]))]))];
        check([SGTrackCoverIn(track) isEqualToString:[@"" stringByPaddingToLength:40 withString:@"11" startingAtIndex:0]], @"a song's cover is the first of its album's");
        check(!SGTrackCoverIn(@[SGPBString(2, @"Song")]) && !SGTrackCoverIn(@[SGPBBytes(3, message(@[SGPBBytes(17, message(@[SGPBBytes(1, message(@[SGPBBytes(1, [NSData dataWithBytes:"ab" length:2])]))]))]))]), @"none without an album, or with an id of another length");

        printf("%s: %d failed\n", failures ? "FAILED" : "all passed", failures);
    }
    return failures ? 1 : 0;
}
