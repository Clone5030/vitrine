#import "SGOtherPlays.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Shared/SpotifyMetadata/SGExtendedMetadata.h"

@implementation SGListedPlay
@end

@implementation SGSongName
@end

// SelectedListContent.contents; ListItems.items; Item.uri and .attributes; ItemAttributes.timestamp and
// .format_attributes; FormatListAttribute.key.
enum { kListContents = 5, kContentsItem = 3, kItemURI = 1, kItemAttributes = 2, kAttributeTime = 2, kAttributeFormat = 11, kFormatKey = 1 };
// spotify.metadata.Track: its name, album, artists and length, and an album's or artist's name.
enum { kTrackName = 2, kTrackAlbum = 3, kTrackArtist = 4, kTrackDuration = 7, kNamed = 2 };

// The clocks of the phone and of whatever told Spotify.
static const int64_t kSameMoment = 3;
static const int64_t kReach = 90;
// How far a song heard whole can be from its length: a crossfade, or the wait for the next one.
static const int64_t kWholeSlack = 5000;
// Spotify's first year, and how far ahead a clock may be.
static const int64_t kFirst = 1199145600, kAhead = 86400;

// The list also has what was saved, or made for the listener, and rows for the albums and playlists the songs are of.
NSArray<SGListedPlay *> *SGListedPlaysIn(NSData *reply) {
    NSMutableArray<SGListedPlay *> *listed = [NSMutableArray array];
    int64_t latest = (int64_t)time(NULL) + kAhead;
    for (SGPBField *item in SGPBParse(SGPBFirst(SGPBParse(reply), kListContents).payload)) {
        if (item.number != kContentsItem || item.wire != 2) continue;
        NSArray<SGPBField *> *fields = SGPBParse(item.payload);
        NSString *uri = SGPBText(SGPBFirst(fields, kItemURI));
        if (![uri hasPrefix:@"spotify:track:"] && ![uri hasPrefix:@"spotify:episode:"]) continue;
        NSArray<SGPBField *> *attributes = SGPBParse(SGPBFirst(fields, kItemAttributes).payload);
        int64_t at = (int64_t)(SGPBFirst(attributes, kAttributeTime).varint / 1000);
        BOOL played = NO;
        for (SGPBField *format in attributes) {
            if (format.number != kAttributeFormat || format.wire != 2) continue;
            if ([SGPBText(SGPBFirst(SGPBParse(format.payload), kFormatKey)) isEqualToString:@"recent_type_played"]) played = YES;
        }
        if (!played || at < kFirst || at > latest || ![SGLogField(uri) isEqualToString:uri]) continue;
        SGListedPlay *play = [SGListedPlay new];
        play.at = at;
        play.uri = uri;
        [listed addObject:play];
    }
    return listed.count ? listed : nil;
}

NSDictionary<NSString *, SGSongName *> *SGSongNamesIn(NSData *reply) {
    NSMutableDictionary<NSString *, SGSongName *> *songs = [NSMutableDictionary dictionary];
    SGMetadataEach(reply, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *track) {
        if (kind != SGMetadataTrack) return;
        SGSongName *song = [SGSongName new];
        song.title = SGPBText(SGPBFirst(track, kTrackName));
        song.artist = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(track, kTrackArtist).payload), kNamed));
        song.album = SGPBText(SGPBFirst(SGPBParse(SGPBFirst(track, kTrackAlbum).payload), kNamed)) ?: @"";
        song.ms = (int64_t)(SGPBFirst(track, kTrackDuration).varint >> 1);   // a signed number: the lowest bit is the sign
        if (song.title.length && song.artist.length) songs[uri] = song;
    });
    return songs;
}

static BOOL isSong(NSString *uri) {
    return [uri hasPrefix:@"spotify:track:"];
}

static NSString *listKey(int64_t at, NSString *uri) {
    return [NSString stringWithFormat:@"%lld %@", at, uri];
}

// Whether one of the sorted times lies between the two, both included.
static BOOL anyBetween(NSArray<NSNumber *> *times, int64_t from, int64_t to) {
    NSUInteger i = [times indexOfObject:@(from) inSortedRange:NSMakeRange(0, times.count)
                                options:NSBinarySearchingInsertionIndex | NSBinarySearchingFirstEqual
                        usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [a compare:b]; }];
    return i < times.count && times[i].longLongValue <= to;
}

@implementation SGOtherPlays {
    NSString *_path;
    NSMutableArray<SGListedPlay *> *_listed;   // oldest first; nil until the file is read
    NSMutableSet<NSString *> *_known;
    NSMutableDictionary<NSString *, SGSongName *> *_songs;
    NSMutableArray<NSNumber *> *_left, *_offs, *_ons;   // each off has the on after it at the same place
    int64_t _erased;
}

- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) _path = [path copy];
    return self;
}

- (void)forget {
    _listed = nil;
    _known = nil;
    _songs = nil;
    _left = nil;
    _offs = nil;
    _ons = nil;
}

- (void)load {
    if (_listed) return;
    _listed = [NSMutableArray array];
    _known = [NSMutableSet set];
    _songs = [NSMutableDictionary dictionary];
    _left = [NSMutableArray array];
    _offs = [NSMutableArray array];
    _ons = [NSMutableArray array];
    _erased = 0;
    // Line by line, as the log is read: an append cut short spoils its own line.
    NSData *data = [NSData dataWithContentsOfFile:_path];
    const char *at = data.bytes, *end = at + data.length;
    while (at < end) {
        const char *stop = memchr(at, '\n', end - at) ?: end;
        NSString *line = [[NSString alloc] initWithBytes:at length:stop - at encoding:NSUTF8StringEncoding];
        at = stop + 1;
        NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
        NSString *what = f.firstObject;
        if ([what isEqualToString:@"played"] && f.count == 3) [self add:f[1].longLongValue uri:f[2]];
        else if ([what isEqualToString:@"left"] && f.count == 2) [_left addObject:@(f[1].longLongValue)];
        else if ([@[@"off", @"on"] containsObject:what] && f.count == 2) [self noteRecording:what.length == 2 at:f[1].longLongValue];
        else if ([what isEqualToString:@"erased"] && f.count == 2) _erased = f[1].longLongValue;
        else if ([what isEqualToString:@"song"] && f.count == 6) {
            SGSongName *song = [SGSongName new];
            song.ms = f[2].longLongValue;
            song.title = f[3];
            song.artist = f[4];
            song.album = f[5];
            _songs[f[1]] = song;
        }
    }
    [self order];
}

- (BOOL)add:(int64_t)at uri:(NSString *)uri {
    NSString *key = listKey(at, uri);
    if (at <= _erased || [_known containsObject:key]) return NO;
    [_known addObject:key];
    SGListedPlay *play = [SGListedPlay new];
    play.at = at;
    play.uri = uri;
    [_listed addObject:play];
    return YES;
}

- (void)order {
    [_listed sortUsingComparator:^NSComparisonResult(SGListedPlay *a, SGListedPlay *b) {
        return a.at < b.at ? NSOrderedAscending : a.at > b.at ? NSOrderedDescending : [a.uri compare:b.uri];
    }];
    [_left sortUsingSelector:@selector(compare:)];
}

- (NSUInteger)take:(NSArray<SGListedPlay *> *)listed {
    [self load];
    NSMutableString *text = [NSMutableString string];
    NSUInteger before = _listed.count;
    for (SGListedPlay *play in listed) {
        if ([self add:play.at uri:play.uri]) [text appendFormat:@"played\t%lld\t%@\n", play.at, play.uri];
    }
    if (text.length) SGAppendText(text, _path);
    [self order];
    return _listed.count - before;
}

// The seconds since the song before, -1 for the first there is.
- (int64_t)gapAt:(NSUInteger)i {
    return i ? _listed[i].at - _listed[i - 1].at : -1;
}

- (NSArray<NSString *> *)unnamed {
    [self load];
    NSMutableOrderedSet<NSString *> *uris = [NSMutableOrderedSet orderedSet];
    [_listed enumerateObjectsUsingBlock:^(SGListedPlay *play, NSUInteger i, BOOL *stop) {
        int64_t gap = [self gapAt:i];
        if (isSong(play.uri) && !self->_songs[play.uri] && (gap < 0 || gap * 1000 >= SGPlayMinimumMs) && ![self wasOffAt:play.at]) [uris addObject:play.uri];
    }];
    return uris.array;
}

- (void)name:(NSDictionary<NSString *, SGSongName *> *)songs {
    [self load];
    NSMutableString *text = [NSMutableString string];
    NSSet<NSString *> *listed = [NSSet setWithArray:[_listed valueForKey:@"uri"]];
    for (NSString *uri in songs) {
        if (![listed containsObject:uri]) continue;
        SGSongName *song = songs[uri];
        _songs[uri] = song;
        [text appendFormat:@"song\t%@\t%lld\t%@\t%@\t%@\n", uri, song.ms, SGLogField(song.title), SGLogField(song.artist), SGLogField(song.album)];
    }
    if (text.length) SGAppendText(text, _path);
}

- (void)leftAt:(int64_t)at {
    // The newest, so they stay in order.
    [_left addObject:@(at)];
    SGAppendText([NSString stringWithFormat:@"left\t%lld\n", at], _path);
}

- (void)recording:(BOOL)on at:(int64_t)at {
    [self load];
    [self noteRecording:on at:at];
    SGAppendText([NSString stringWithFormat:@"%@\t%lld\n", on ? @"on" : @"off", at], _path);
}

- (void)noteRecording:(BOOL)on at:(int64_t)at {
    BOOL open = _offs.count > _ons.count;
    if (on && open) [_ons addObject:@(at)];
    else if (!on && !open) [_offs addObject:@(at)];
}

- (BOOL)wasOffAt:(int64_t)at {
    for (NSUInteger i = 0; i < _offs.count; i++) {
        if (at >= _offs[i].longLongValue && (i >= _ons.count || at <= _ons[i].longLongValue)) return YES;
    }
    return NO;
}

- (NSArray<SGPlay *> *)playsBeside:(NSArray<SGPlay *> *)own {
    [self load];
    if (!_listed.count) return @[];
    int64_t oldest = _listed.firstObject.at - kReach, from = INT64_MAX, to = INT64_MIN;
    NSMutableArray<NSNumber *> *ends = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *endsOf = [NSMutableDictionary dictionary];
    for (SGPlay *play in own) {
        // The basic export gives no address, and its ends are whole minutes.
        if (play.fromSpotify || (!play.uri.length && play.end % 60 == 0)) {
            from = MIN(from, play.end);
            to = MAX(to, play.end);
        }
        if (play.end < oldest) continue;
        [ends addObject:@(play.end)];
        for (NSString *name in @[play.uri, play.title.lowercaseString]) {
            if (!name.length) continue;
            if (!endsOf[name]) endsOf[name] = [NSMutableArray array];
            [endsOf[name] addObject:@(play.end)];
        }
    }
    [ends sortUsingSelector:@selector(compare:)];
    for (NSMutableArray<NSNumber *> *some in endsOf.objectEnumerator) [some sortUsingSelector:@selector(compare:)];

    NSMutableArray<SGPlay *> *others = [NSMutableArray array];
    for (NSUInteger i = 0; i < _listed.count; i++) {
        SGListedPlay *listed = _listed[i];
        SGSongName *song = isSong(listed.uri) ? _songs[listed.uri] : nil;
        int64_t gap = [self gapAt:i], at = listed.at;
        if (!song || (gap >= 0 && gap * 1000 < SGPlayMinimumMs) || (at >= from && at <= to) || [self wasOffAt:at]) continue;
        if (anyBetween(_left, at - kSameMoment, at + kSameMoment) || anyBetween(ends, at - kSameMoment, at + kSameMoment)) continue;
        int64_t since = MIN(at - kReach, gap < 0 ? at : at - gap - kSameMoment), until = at + MAX(kReach, song.ms / 1000);
        if (anyBetween(endsOf[listed.uri], since, until) || anyBetween(endsOf[song.title.lowercaseString], since, until)) continue;

        SGPlay *play = [SGPlay new];
        play.uri = listed.uri;
        play.title = song.title;
        play.artist = song.artist;
        play.album = song.album;
        play.end = at;
        if (gap >= 0 && song.ms > 0) {
            if (llabs(gap * 1000 - song.ms) <= kWholeSlack) play.ms = song.ms;
            else if (gap * 1000 > song.ms) play.end = at - gap + song.ms / 1000;
        }
        [others addObject:play];
    }
    return others;
}

- (void)eraseAt:(int64_t)now {
    [self load];
    BOOL off = _offs.count > _ons.count;
    [self forget];
    [NSFileManager.defaultManager removeItemAtPath:_path error:nil];
    SGAppendText([NSString stringWithFormat:@"erased\t%lld\n%@", now, off ? [NSString stringWithFormat:@"off\t%lld\n", now] : @""], _path);
}

@end
