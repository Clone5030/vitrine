#import "SGDJMessages.h"
#import "Shared/AdBlock/Protobuf.h"

// The cover Spotify's own DJ has.
static NSString *const kCover = @"https://lexicon-assets.spotifycdn.com/DJ-Beta-CoverArt-300.jpg";

static NSArray<SGPBField *> *inside(SGPBField *field) {
    return field.wire == 2 ? SGPBParse(field.payload) : nil;
}

BOOL SGDJPlayRequest(NSData *payload, NSString **prompt) {
    // PlaylistPlayRequest: 2 context (3 uri), 7 raw_signal (1 id, 3 parameters in base64).
    NSArray *request = SGPBParse(payload);
    if (![SGPBText(SGPBFirst(inside(SGPBFirst(request, 2)), 3)) isEqualToString:SGDJPlaylistURI]) return NO;
    NSArray *signal = inside(SGPBFirst(request, 7));
    if ([SGPBText(SGPBFirst(signal, 1)) isEqualToString:@"prompt"]) {
        NSString *parameters = SGPBText(SGPBFirst(signal, 3));
        NSData *body = parameters ? [[NSData alloc] initWithBase64EncodedString:parameters options:0] : nil;
        *prompt = body ? SGPBText(SGPBFirst(SGPBParse(body), 1)) : nil;
    }
    return YES;
}

NSData *SGDJPlayAnswer(void) {
    return SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBVarint(1, 200)]))]);
}

@implementation SGDJSave
@end

static NSArray<NSString *> *texts(NSArray<SGPBField *> *fields, uint32_t number) {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (SGPBField *field in fields) if (field.number == number && SGPBText(field)) [all addObject:SGPBText(field)];
    return all;
}

SGDJSave *SGDJSaveIn(NSString *service, NSString *method, NSData *payload) {
    BOOL collection = [service isEqualToString:@"spotify.collection_esperanto.proto.CollectionService"];
    if (!collection && ![service isEqualToString:@"spotify.playlist_esperanto.proto.PlaylistService"]) return nil;
    SGDJSave *save = [SGDJSave new];
    NSArray<NSString *> *songs;
    if (collection) {
        // The kind of note, and the field with the address or addresses. CollectionAddRemoveItemsRequest: 1 uri, or 2 items (1 uri). CollectionBanRequest:
        // 1 context_source, 2 uri. BanInPlayContextRequest: 1 context_uri, 2 item_uri.
        NSArray<NSNumber *> *does = @{
            @"Add": @[@(SGDJNoteLiked), @1], @"Remove": @[@(SGDJNoteUnliked), @1],
            @"Ban": @[@(SGDJNoteHidden), @2], @"Unban": @[@(SGDJNoteUnhidden), @2],
            @"BanGlobal": @[@(SGDJNoteHidden), @1], @"UnbanGlobal": @[@(SGDJNoteUnhidden), @1],
            @"BanInPlayContext": @[@(SGDJNoteHidden), @2], @"UnbanInPlayContext": @[@(SGDJNoteUnhidden), @2],
        }[method];
        if (!does) return nil;
        NSArray<SGPBField *> *request = SGPBParse(payload);
        save.what = does[0].unsignedShortValue;
        songs = texts(request, does[1].unsignedIntValue);
        if (does[1].intValue == 1) for (SGPBField *item in request) if (item.number == 2) songs = [songs arrayByAddingObjectsFromArray:texts(inside(item), 1)];
    } else {
        // PlaylistModificationRequest: 1 uri, 2 request (1 operation, 7 uris). What is taken out by its row names no song.
        if (![method isEqualToString:@"Modify"]) return nil;
        NSArray<SGPBField *> *request = SGPBParse(payload), *change = inside(SGPBFirst(request, 2));
        NSString *operation = SGPBText(SGPBFirst(change, 1));
        if (![operation isEqualToString:@"add"] && ![operation isEqualToString:@"remove"]) return nil;
        save.what = [operation isEqualToString:@"add"] ? SGDJNoteAdded : SGDJNoteRemoved;
        save.context = SGPBText(SGPBFirst(request, 1));
        songs = texts(change, 7);
    }
    songs = [songs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'spotify:track:'"]];   // not albums, artists and shows
    save.songs = [NSOrderedSet orderedSetWithArray:songs].array;
    return songs.count ? save : nil;
}

NSData *SGDJPlaylistRequest(NSString *name, NSArray<NSString *> *songs) {
    // RootlistModificationRequest: 2 request. ModificationRequest: 1 operation, 2 before, 4 name, 5 playlist, 7 uris.
    NSMutableArray<SGPBField *> *change = [NSMutableArray arrayWithArray:@[SGPBString(1, @"create"), SGPBString(2, @"start"), SGPBString(4, name), SGPBVarint(5, 1)]];
    for (NSString *song in songs) [change addObject:SGPBString(7, song)];
    return SGPBSerialize(@[SGPBBytes(2, SGPBSerialize(change))]);
}

BOOL SGDJPlaylistMade(NSData *answer) {
    // RootlistModificationResponse: 1 status (1 status_code), 2 response (1 success, 2 uri).
    NSArray<SGPBField *> *fields = [answer isKindOfClass:NSData.class] ? SGPBParse(answer) : nil, *made = inside(SGPBFirst(fields, 2));
    return SGPBFirst(made, 1).varint && [SGPBText(SGPBFirst(made, 2)) hasPrefix:@"spotify:playlist:"];
}

// YourLibraryRequestHeader (field 1 of the request).
enum { kLower = 10, kSkip = 11, kLength = 12, kText = 13, kFilters = 14, kFolder = 16, kTag = 24, kUpper = 37 };

SGDJLibraryPart SGDJLibraryPartOf(NSData *request) {
    NSArray *header = inside(SGPBFirst(SGPBParse(request), 1));
    if (!header || SGPBFirst(header, kLower) || SGPBFirst(header, kUpper) || SGPBFirst(header, kFolder).varint || SGPBFirst(header, kTag).payload.length) return SGDJLibraryOther;
    // Filters: 1, packed, where 2 is Playlists. Any other one, Downloaded among them, leaves the DJ out.
    for (SGPBField *filter in inside(SGPBFirst(header, kFilters))) {
        if (filter.number != 1) continue;
        const uint8_t playlists = 2;
        if (filter.wire == 2 ? ![filter.payload isEqual:[NSData dataWithBytes:&playlists length:1]] : filter.varint != playlists) return SGDJLibraryOther;
    }
    NSString *text = SGPBText(SGPBFirst(header, kText));
    if (text.length && ![SGDJName localizedCaseInsensitiveContainsString:text]) return SGDJLibraryOther;
    return SGPBFirst(header, kSkip).varint ? SGDJLibraryLater : SGDJLibraryFirst;
}

NSData *SGDJLibraryShifted(NSData *request) {
    return SGPBEdit(request, @[@1], ^NSData *(NSData *inner) {
        NSMutableArray<SGPBField *> *header = SGPBParse(inner);
        SGPBFirst(header, kSkip).varint -= 1;
        return SGPBSerialize(header);
    });
}

NSData *SGDJLibraryList(NSData *request) {
    NSMutableArray<SGPBField *> *header = [NSMutableArray array];
    for (SGPBField *field in inside(SGPBFirst(SGPBParse(request), 1))) if (field.number != kSkip && field.number != kLength) [header addObject:field];
    return SGPBSerialize(header);
}

static NSData *row(void) {
    uint64_t now = (uint64_t)NSDate.date.timeIntervalSince1970;
    // YourLibraryEntityInfo: 9 offline_availability, 11 add_time, 12 last_played. YourLibraryPlaylistExtraInfo:
    // 1 creator_name, 6 can_view, 8 creator_uri.
    NSData *info = SGPBSerialize(@[SGPBString(2, SGDJName), SGPBString(3, SGDJPlaylistURI), SGPBString(6, kCover), SGPBVarint(9, 1), SGPBVarint(11, now), SGPBVarint(12, now)]);
    NSData *playlist = SGPBSerialize(@[SGPBString(1, @"Vitrine"), SGPBVarint(6, 1), SGPBString(8, @"spotify:user:spotify")]);
    return SGPBSerialize(@[SGPBBytes(1, info), SGPBBytes(4, playlist)]);
}

NSData *SGDJLibraryAnswer(NSData *answer, SGDJLibraryPart part, BOOL *held) {
    *held = NO;
    NSMutableArray<SGPBField *> *fields = SGPBParse(answer);
    if (!fields) return nil;
    NSUInteger under = NSNotFound, header = NSNotFound;
    for (NSUInteger i = 0; i < fields.count; i++) {
        SGPBField *field = fields[i];
        if (field.number == 1) header = i;
        if (field.number != 2) continue;
        NSMutableArray<SGPBField *> *info = [inside(SGPBFirst(inside(field), 1)) mutableCopy];
        if ([SGPBText(SGPBFirst(info, 3)) isEqualToString:SGDJPlaylistURI]) {
            *held = YES;
            if (part == SGDJLibraryLater) {   // the row at the start stands for it, and the count stays right
                [fields removeObjectAtIndex:i];
                return SGPBSerialize(fields);
            }
            // The first answer after a launch can have it without a name and a cover.
            if (SGPBFirst(info, 2)) [info removeObject:SGPBFirst(info, 2)];
            [info insertObject:SGPBString(2, SGDJName) atIndex:0];
            if (!SGPBFirst(info, 6).payload.length) [info addObject:SGPBString(6, kCover)];
            field.payload = SGPBEdit(field.payload, @[@1], ^NSData *(NSData *old) { return SGPBSerialize(info); }) ?: field.payload;
            return SGPBSerialize(fields);
        }
        if (under == NSNotFound && !SGPBFirst(info, 7).varint) under = i;
    }
    if (part == SGDJLibraryFirst) [fields insertObject:SGPBBytes(2, row()) atIndex:under != NSNotFound ? under : fields.count];
    // YourLibraryResponseHeader: 17 total_count, which Spotify leaves out at 0.
    if (header != NSNotFound) {
        NSMutableArray<SGPBField *> *counts = SGPBParse(fields[header].payload);
        SGPBField *total = SGPBFirst(counts, 17);
        if (total) total.varint += 1;
        else [counts addObject:SGPBVarint(17, 1)];
        fields[header].payload = SGPBSerialize(counts);
    }
    return SGPBSerialize(fields);
}
