#import "ArtistBlock.h"
#import "Core/SGPrefs.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Haptics/Haptics.h"

NSString *const SGArtistURI = @"uri";
NSString *const SGArtistName = @"name";
NSString *const SGSongArtist = @"artist";
NSString *const SGSongISRC = @"isrc";

static const NSUInteger kISRCTries = 3;

static const NSInteger kMaxCredits = 32;

// More than an album side by one artist in a playlist, few enough that an endless list stops in seconds.
const NSInteger SGSkipsInARow = 10;
// A track heard for longer than this was not skipped: the next skip starts a new run.
static const CFTimeInterval kSkipGap = 10;

BOOL SGSkipRunTakes(SGSkipRun *run, BOOL blocked, CFTimeInterval now) {
    if (!blocked || now - run->last > kSkipGap) run->skips = 0;
    if (!blocked || run->skips >= SGSkipsInARow) return NO;
    run->skips++;
    run->last = now;
    return YES;
}

static NSArray<NSDictionary *> *listAt(NSString *key) {
    NSArray *list = SGArray(key) ?: @[];
    // An entry of another shape, from a settings file made by hand, is left out. Asked for each track: the list as it is
    // when all fit.
    NSIndexSet *fit = [list indexesOfObjectsPassingTest:^BOOL(id item, NSUInteger i, BOOL *stop) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[SGArtistURI] isKindOfClass:NSString.class]) return NO;
        for (NSString *field in @[SGArtistName, SGSongArtist, SGSongISRC]) {
            if (item[field] && ![item[field] isKindOfClass:NSString.class]) return NO;
        }
        return YES;
    }];
    return fit.count == list.count ? list : [list objectsAtIndexes:fit];
}

static BOOL listed(NSString *key, NSString *uri) {
    return uri.length && [[listAt(key) valueForKey:SGArtistURI] containsObject:uri];
}

static void add(NSString *key, NSDictionary *item) {
    if (listed(key, item[SGArtistURI])) return;
    [NSUserDefaults.standardUserDefaults setObject:[listAt(key) arrayByAddingObject:item] forKey:key];
}

static void removeFrom(NSString *key, NSString *field, NSString *value) {
    NSPredicate *other = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *bindings) {
        return ![item[field] isEqual:value];
    }];
    [NSUserDefaults.standardUserDefaults setObject:[listAt(key) filteredArrayUsingPredicate:other] forKey:key];
}

NSArray<NSDictionary *> *SGBlockedArtists(void) {
    return listAt(SGKeyArtistBlockList);
}

BOOL SGArtistBlocked(NSString *uri) {
    return listed(SGKeyArtistBlockList, uri);
}

void SGBlockArtist(NSDictionary *artist) {
    add(SGKeyArtistBlockList, artist);
}

void SGUnblockArtist(NSString *uri) {
    removeFrom(SGKeyArtistBlockList, SGArtistURI, uri);
}

NSArray<NSDictionary *> *SGBlockedSongs(void) {
    return listAt(SGKeySongBlockList);
}

static BOOL recordingListed(NSString *isrc) {
    return isrc && [[SGBlockedSongs() valueForKey:SGSongISRC] containsObject:isrc];
}

BOOL SGSongBlocked(NSString *uri) {
    return listed(SGKeySongBlockList, uri) || recordingListed(SGKnownISRC(uri));
}

void SGAskSongBlocked(NSString *uri, void (^answer)(BOOL blocked)) {
    BOOL blocked = SGSongBlocked(uri), codes = NO;
    for (NSDictionary *song in SGBlockedSongs()) if (song[SGSongISRC]) codes = YES;
    if (blocked || !codes || ![uri hasPrefix:@"spotify:track:"]) {
        answer(blocked);
        return;
    }
    // Asked of the list again: the song can have been unblocked meanwhile.
    SGSpotifyISRC(uri, kISRCTries, ^(NSString *isrc) { answer(listed(SGKeySongBlockList, uri) || recordingListed(isrc)); });
}

static void fillISRC(NSString *uri, NSUInteger tries) {
    SGSpotifyISRC(uri, tries, ^(NSString *isrc) {
        if (!isrc) return;
        NSMutableArray<NSDictionary *> *songs = [NSMutableArray array];
        for (NSDictionary *song in SGBlockedSongs()) {
            NSMutableDictionary *now = [song mutableCopy];
            if ([song[SGArtistURI] isEqualToString:uri]) now[SGSongISRC] = isrc;
            [songs addObject:now];
        }
        [NSUserDefaults.standardUserDefaults setObject:songs forKey:SGKeySongBlockList];
    });
}

void SGFillSongISRCs(void) {
    // One a call, in turn: a song Spotify never answers for holds none of the others up.
    static NSUInteger turn;
    NSArray<NSDictionary *> *missing = [SGBlockedSongs() filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"%K == nil", SGSongISRC]];
    if (missing.count) fillISRC(missing[turn++ % missing.count][SGArtistURI], 1);
}

void SGBlockSong(NSString *uri, NSString *title, NSString *artist) {
    if (!uri.length) return;
    if (!SGSongBlocked(uri)) {
        add(SGKeySongBlockList, @{SGArtistURI: uri, SGArtistName: title.length ? title : uri, SGSongArtist: artist ?: @""});
        fillISRC(uri, kISRCTries);
    }
    SGSkipIfPlaying(uri);
}

void SGUnblockSong(NSString *uri) {
    NSString *isrc = SGKnownISRC(uri);
    for (NSDictionary *song in SGBlockedSongs()) if ([song[SGArtistURI] isEqualToString:uri]) isrc = song[SGSongISRC] ?: isrc;
    removeFrom(SGKeySongBlockList, SGArtistURI, uri);
    if (isrc) removeFrom(SGKeySongBlockList, SGSongISRC, isrc);
}

static NSString *uriString(id value) {
    if ([value isKindOfClass:NSURL.class]) return ((NSURL *)value).absoluteString;
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static void addArtist(NSMutableArray<NSDictionary *> *artists, NSString *uri, NSString *name) {
    if (![uri hasPrefix:@"spotify:artist:"]) return;
    for (NSDictionary *artist in artists) {
        if ([artist[SGArtistURI] isEqualToString:uri]) return;
    }
    [artists addObject:@{SGArtistURI: uri, SGArtistName: name.length ? name : uri}];
}

static NSString *nameString(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

NSArray<NSDictionary *> *SGArtistsOfTrack(id object) {
    if (![object respondsToSelector:@selector(artistURI)] || ![object respondsToSelector:@selector(metadata)]) return @[];
    SPTPlayerTrack *track = object;
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    NSMutableArray<NSDictionary *> *artists = [NSMutableArray array];
    addArtist(artists, uriString(track.artistURI), nameString(track.artistName));
    addArtist(artists, uriString(metadata[@"artist_uri"]), nameString(metadata[@"artist_name"]));
    for (NSInteger i = 1; i < kMaxCredits; i++) {
        NSString *uri = uriString(metadata[[NSString stringWithFormat:@"artist_uri:%ld", (long)i]]);
        if (!uri) break;
        addArtist(artists, uri, nameString(metadata[[NSString stringWithFormat:@"artist_name:%ld", (long)i]]));
    }
    return artists;
}
