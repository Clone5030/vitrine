// PetitLyrics (プチリリ), a Japanese catalog, line timed. Its search reads a romanized artist as the Japanese one
// ("Kenshi Yonezu" finds 米津玄師), so the artist goes with the title first: a title alone found another song. A
// song often has several copies, SyncPower's official sync and users' uploads; the official one is taken, else the
// copy nearest the track's length. The text comes as lyricsType 1 and the timing as lyricsType 2, a small binary
// sheet whose line starts are XORed with a key from its header; lines and starts are paired only when their counts
// agree, else the text is kept untimed. Timing is asked for as the word timed lyricsType 3, an XML document of lines
// and their timed words, which needs no text apart; the server sends the type 2 sheet in its place to every public
// client id now, even for a copy another project once got word timing for (1120119), so the XML is read only in case
// that changes. The request fields and the sheet's layout follow Lyra's PetitLyrics.swift and
// PetitLyricsDecoder.swift (github.com/mhaibaraai/Lyra, MIT).
#import "Core/SGCore.h"
#import "LyricsSources.h"

static NSString *const kAPI = @"https://p1.petitlyrics.com/api/GetPetitLyricsData.php";
static const NSInteger kLengthSlackMs = 8000;
static const NSUInteger kMostBytes = 1 << 20, kMostLines = 10000, kMostSongs = 20;

// The reply's status and each song's fields, by element name.
@interface SGPetitReply : NSObject <NSXMLParserDelegate>
@property (nonatomic) NSString *status;
@property (nonatomic) NSMutableArray<NSMutableDictionary<NSString *, NSString *> *> *songs;
@property (nonatomic) NSMutableString *text;
@property (nonatomic) BOOL inSong;
@end

@implementation SGPetitReply
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified attributes:(NSDictionary *)attributes {
    if ([name isEqualToString:@"song"]) {
        self.inSong = self.songs.count < kMostSongs;
        if (self.inSong) [self.songs addObject:[NSMutableDictionary dictionary]];
    }
    self.text = [NSMutableString string];
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    [self.text appendString:string];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified {
    NSString *value = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if ([name isEqualToString:@"status"]) self.status = value;
    else if ([name isEqualToString:@"song"]) self.inSong = NO;
    else if (self.inSong) self.songs.lastObject[name] = value;
    self.text = [NSMutableString string];
}
@end

// The songs of a reply that went through, nil when it did not.
static NSArray<NSDictionary<NSString *, NSString *> *> *songsIn(NSData *body) {
    if (!body.length || body.length > kMostBytes) return nil;
    NSString *xml = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    if (!xml || [xml rangeOfString:@"<!DOCTYPE" options:NSCaseInsensitiveSearch].location != NSNotFound) return nil;
    SGPetitReply *reply = [SGPetitReply new];
    reply.songs = [NSMutableArray array];
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:body];
    parser.shouldResolveExternalEntities = NO;
    parser.delegate = reply;
    if (![parser parse] || ![reply.status isEqualToString:@"00000000"]) return nil;
    return reply.songs;
}

static NSData *sheetIn(NSDictionary<NSString *, NSString *> *song) {
    NSString *packed = song[@"lyricsData"];
    return packed.length ? [[NSData alloc] initWithBase64EncodedString:packed options:NSDataBase64DecodingIgnoreUnknownCharacters] : nil;
}

static uint16_t u16(const uint8_t *bytes, NSUInteger at) { return bytes[at] | bytes[at + 1] << 8; }

NSArray<NSNumber *> *SGPetitLyricsLineStarts(NSData *sheet) {
    const uint8_t *bytes = sheet.bytes;
    const NSUInteger table = 0xCC;
    if (sheet.length < table || memcmp(bytes, "MHDROBJT", 8) || memcmp(bytes + 0x2C, "MLRCOBJT", 8)) return nil;
    NSUInteger count = u16(bytes, 0x38) | (NSUInteger)u16(bytes, 0x3A) << 16;
    NSUInteger slot = u16(bytes, 0x42);
    if (!count || count > kMostLines || sheet.length < table + count * 2) return nil;
    if (slot && sheet.length != table + count * 2 + slot * count) return nil;
    uint16_t id = u16(bytes, 0x1A), key = id;
    // Some sheets swap the two-bit groups of the id pairwise to make the key.
    if (bytes[0x19]) key = (id & 0x0003) | (id & 0x000C) << 2 | (id & 0x0030) >> 2 | (id & 0x00C0) << 2
                         | (id & 0x0300) >> 2 | (id & 0x0C00) << 2 | (id & 0x3000) >> 2 | (id & 0xC000);
    NSMutableArray<NSNumber *> *starts = [NSMutableArray arrayWithCapacity:count];
    NSUInteger wraps = 0, previous = 0;
    for (NSUInteger i = 0; i < count; i++) {
        // Centiseconds in 16 bits, so a later start below an earlier one has gone past 65535.
        NSUInteger cs = u16(bytes, table + 2 * i) ^ key;
        if (i && cs < previous) wraps++;
        previous = cs;
        [starts addObject:@((cs + wraps * 65536) * 10)];
    }
    return starts;
}

// The word timed XML: <wsy><line><linestring/><word><starttime/><endtime/><wordstring/></word>...</line>...</wsy>,
// times in ms, one word per letter of a Latin word or per character of Japanese, a space a word of its own.
@interface SGPetitWords : NSObject <NSXMLParserDelegate>
@property (nonatomic) NSMutableArray<SGKaraokeLine *> *lines;
@property (nonatomic) NSMutableArray<SGKaraokePiece *> *pieces;
@property (nonatomic) SGKaraokePiece *piece;
@property (nonatomic) NSMutableString *text;
@property (nonatomic) BOOL started, rooted;   // the first element seen, and it was <wsy>
@end

@implementation SGPetitWords
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified attributes:(NSDictionary *)attributes {
    if (!self.started) {
        self.started = YES;
        self.rooted = [name isEqualToString:@"wsy"];
        if (!self.rooted) [parser abortParsing];
    } else if ([name isEqualToString:@"line"]) {
        self.pieces = [NSMutableArray array];
    } else if ([name isEqualToString:@"word"] && self.pieces) {
        self.piece = [SGKaraokePiece new];
        self.piece.start = self.piece.end = self.pieces.lastObject.end;
    }
    self.text = [NSMutableString string];
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
    [self.text appendString:string];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified {
    NSString *value = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    SGKaraokePiece *piece = self.piece;
    // An empty time (they come) keeps the one before it.
    if ([name isEqualToString:@"starttime"] && value.length) piece.start = piece.end = value.integerValue;
    else if ([name isEqualToString:@"endtime"] && value.length) piece.end = MAX(value.integerValue, piece.start);
    else if ([name isEqualToString:@"wordstring"]) piece.text = value;
    else if ([name isEqualToString:@"word"] && piece) {
        [self.pieces addObject:piece];
        self.piece = nil;
    } else if ([name isEqualToString:@"line"] && self.pieces) {
        SGKaraokeLine *line = self.pieces.count ? SGKaraokePieceLine(self.pieces, self.pieces.firstObject.start, self.pieces.lastObject.end) : nil;
        if (line) [self.lines addObject:line];
        if (self.lines.count >= kMostLines) [parser abortParsing];
        self.pieces = nil;
    }
    self.text = [NSMutableString string];
}
@end

NSArray<SGKaraokeLine *> *SGPetitLyricsWordLines(NSData *xml) {
    if (!xml.length || xml.length > kMostBytes) return nil;
    NSString *whole = [[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding];
    if (!whole || [whole rangeOfString:@"<!DOCTYPE" options:NSCaseInsensitiveSearch].location != NSNotFound) return nil;
    SGPetitWords *words = [SGPetitWords new];
    words.lines = [NSMutableArray array];
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:xml];
    parser.shouldResolveExternalEntities = NO;
    parser.delegate = words;
    [parser parse];
    return words.rooted && words.lines.count ? words.lines : nil;
}

// `read`, when there is one, turns the songs into what `done` gets, on the session's queue, so a large reply is
// not decoded on the main queue; it is not called when the request failed.
static void post(NSDictionary<NSString *, NSString *> *fields, id (^read)(NSArray<NSDictionary<NSString *, NSString *> *> *songs), void (^done)(id read)) {
    NSMutableDictionary *form = [fields mutableCopy];
    form[@"clientAppId"] = @"p1110417";
    form[@"terminalType"] = @"10";
    SGLyricsPostFormThen([NSURL URLWithString:kAPI], form, ^id(NSData *body) {
        NSArray *songs = songsIn(body);
        if (!songs && body.length) SGLyricsNoteRefusal(@"petitlyrics");   // a search that finds nothing goes through, with no songs
        return songs && read ? read(songs) : songs;
    }, done);
}

// Whether the song PetitLyrics found is the track: its title and artist the track's, or, with the artist written in
// another script, its title the track's; and its length the track's when both are known.
static BOOL fits(NSDictionary<NSString *, NSString *> *song, SGLyricsQuery *query) {
    NSInteger ms = song[@"duration"].integerValue, wanted = query.seconds * 1000;
    BOOL timed = ms > 0 && wanted > 0;
    if (timed && labs(ms - wanted) > kLengthSlackMs) return NO;
    NSString *title = song[@"title"] ?: @"", *artist = song[@"artist"] ?: @"";
    if (SGLyricsSongRank(query.title, query.artist, title, @[artist])) return YES;
    return timed && SGLyricsOtherScript(artist, SGLyricsLeadArtist(query.artist))
        && [SGLyricsMatchKey(title) isEqualToString:SGLyricsMatchKey(query.title)];
}

static SGLyricsResult *resultFor(NSString *text, NSArray<NSNumber *> *starts) {
    NSMutableArray<NSString *> *rows = [[[text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
        componentsSeparatedByString:@"\n"] mutableCopy];
    while (rows.count > starts.count && ![rows.lastObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length)
        [rows removeLastObject];
    NSArray<SGKaraokeLine *> *lines = starts && rows.count == starts.count ? SGKaraokeEstimatedLines(starts, rows) : nil;
    if (!lines.count) return SGLyricsPlainResult(rows);
    SGLyricsResult *result = [SGLyricsResult new];
    result.synced = YES;
    result.karaokeLines = lines;
    NSArray<NSNumber *> *pageStarts;
    NSArray<NSString *> *pageTexts;
    SGLyricsPageLines(lines, &pageStarts, &pageTexts);
    result.starts = pageStarts;
    result.texts = pageTexts;
    return result;
}

// The official copy among the songs that fit the track, else the one nearest its length; nil for none.
static NSDictionary<NSString *, NSString *> *bestSong(NSArray<NSDictionary<NSString *, NSString *> *> *songs, SGLyricsQuery *query) {
    NSInteger wanted = query.seconds * 1000;
    NSDictionary<NSString *, NSString *> *found = nil;
    for (NSDictionary<NSString *, NSString *> *song in songs) {
        if (!song[@"lyricsId"].length || !fits(song, query)) continue;
        BOOL official = [song[@"isOfficial"] isEqualToString:@"1"], foundOfficial = [found[@"isOfficial"] isEqualToString:@"1"];
        NSInteger off = labs(song[@"duration"].integerValue - wanted), foundOff = labs(found[@"duration"].integerValue - wanted);
        if (!found || official > foundOfficial || (official == foundOfficial && off < foundOff)) found = song;
    }
    return found;
}

// Searches by title and artist, then, when nothing found fits, by the title alone: PetitLyrics spells some artists
// in a way its artist search does not match, and fits() still checks each song's artist and length.
static void findSong(SGLyricsQuery *query, NSString *lead, BOOL withArtist, void (^then)(NSDictionary<NSString *, NSString *> *song)) {
    NSInteger wanted = query.seconds * 1000;
    NSMutableDictionary *search = [@{@"key_title": query.title, @"maxCount": @(kMostSongs).stringValue} mutableCopy];
    if (withArtist) search[@"key_artist"] = lead;
    if (wanted > 0) search[@"key_duration"] = @(wanted).stringValue;
    post(search, nil, ^(NSArray<NSDictionary<NSString *, NSString *> *> *songs) {
        NSDictionary<NSString *, NSString *> *found = bestSong(songs, query);
        if (!found && songs && withArtist) {
            findSong(query, lead, NO, then);
            return;
        }
        if (!found) SGLog(@"petitlyrics: none of %lu songs fits %@ by %@", (unsigned long)songs.count, query.title, lead);
        then(found);
    });
}

SGLyricsAsk SGPetitLyricsAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    NSString *lead = SGLyricsLeadArtist(query.artist);
    if (!SGLyricsMatchKey(query.title).length || !SGLyricsMatchKey(lead).length) {
        done(nil);
        return;
    }
    findSong(query, lead, YES, ^(NSDictionary<NSString *, NSString *> *found) {
        if (!found) {
            done(nil);
            return;
        }
        NSString *lyricsID = found[@"lyricsId"];
        void (^answer)(SGLyricsResult *) = ^(SGLyricsResult *result) {
            SGLog(@"petitlyrics: %@ by %@ has %lu %@ lines (copy %@)", query.title, lead, (unsigned long)result.karaokeLines.count,
                  result.wordTimed ? @"word timed" : result.synced ? @"line timed" : @"untimed", lyricsID);
            done(result);
        };
        // The text alone, paired with the sheet's starts when there are some.
        void (^withText)(NSArray<NSNumber *> *) = ^(NSArray<NSNumber *> *starts) {
            post(@{@"key_lyricsId": lyricsID, @"lyricsType": @"1"}, ^id(NSArray<NSDictionary<NSString *, NSString *> *> *plain) {
                NSData *data = sheetIn(plain.firstObject);
                NSString *text = data.length <= kMostBytes ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
                return text.length ? resultFor(text, starts) : nil;
            }, ^(SGLyricsResult *result) {
                if (result) answer(result);
                else done(nil);
            });
        };
        if ([found[@"availableLyricsType"] isEqualToString:@"1"]) {
            withText(nil);
            return;
        }
        // The word timed lines as a result, else the sheet's starts (an empty array when it has none), nil when the
        // request failed.
        post(@{@"key_lyricsId": lyricsID, @"lyricsType": @"3"}, ^id(NSArray<NSDictionary<NSString *, NSString *> *> *timing) {
            NSData *data = sheetIn(timing.firstObject);
            NSArray<SGKaraokeLine *> *lines = SGPetitLyricsWordLines(data);
            if (!lines) return SGPetitLyricsLineStarts(data) ?: @[];
            SGLyricsResult *result = [SGLyricsResult new];
            result.synced = result.wordTimed = YES;
            result.karaokeLines = lines;
            NSArray<NSNumber *> *pageStarts;
            NSArray<NSString *> *pageTexts;
            SGLyricsPageLines(lines, &pageStarts, &pageTexts);
            result.starts = pageStarts;
            result.texts = pageTexts;
            return result;
        }, ^(id timing) {
            if ([timing isKindOfClass:SGLyricsResult.class]) answer(timing);
            else withText([timing count] ? timing : nil);
        });
    });
};
