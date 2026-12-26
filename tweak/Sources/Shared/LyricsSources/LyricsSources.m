// The chain: every source in the order the Lyrics page puts them in, asked one after another, the
// first with timed lyrics answering for the track.
//
// Stopping at the first answer is what makes the lyrics card under the player appear at all. For a
// track Spotify has no lyrics of its own for, the card is only offered when the answer to Spotify's
// lyrics request arrives within about a second of the player building its list of cards; a walk that
// went on through every source for word timing took three seconds and more, and the card never came.
// So the order is the priority, as it reads on the Lyrics page: a source further down is only asked
// when those above it had nothing timed, and then only for what they lacked.
//
// On a slow connection a source can take many seconds to answer or to fail, so one that is not back after
// kHeadStart no longer holds the next: that one is asked while the first is still out. The order stays the
// priority, but an answer waits only kHigherWait for the sources above it, and the walk ends at kWalkLimit with
// the best it has. Lyrics timed finer from a source that was still out replace it when they come (takeLate).
//
// A track up next can be listed under another version's name and length than the ones it has once it plays, by the
// same id, and what the sources had for that version is not the song's. So when the names of the track playing differ
// from the ones its walk asked under, it is asked for again (SGLyricsPlaying).
#import "Core/SGLRU.h"
#import "Core/SGCore.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Settings/SGSourcesPage.h"
#import "Settings/SGPageStyle.h"
#import "Headers/SPTPlayer.h"
#import <stdatomic.h>

static const NSTimeInterval kTimeout = 6;
// harness/lyrics-walk makes the walk's second shorter.
#ifndef SGLyricsSecond
#define SGLyricsSecond 1.0
#endif
// How long the source asked last has to itself. All of them asked in turn took a little over 3 s, so one that needs
// 2 s is not merely the usual wait; and the player gives the lyrics card 5 s (SGLyricsForcedFlag), which leaves
// time for the next source to answer.
static const NSTimeInterval kHeadStart = 2 * SGLyricsSecond;
// How long an answer waits for the sources above it that are still out. They have had more than kHeadStart by then.
static const NSTimeInterval kHigherWait = 0.5 * SGLyricsSecond;
// How long after the walk began the order's answer still waits for a source the user picked for the track: inside the
// 5 s the player gives the lyrics card. A pick that answers later is shown then (takeLate).
static const NSTimeInterval kPickWait = 4 * SGLyricsSecond;
// The longest a walk takes: with every source hanging, enough for ten to be asked, which is the default order without
// the user's files and Spicy Lyrics, neither of which waits for a server when not set up.
static const NSTimeInterval kWalkLimit = 20 * SGLyricsSecond;
// How long the names of the track playing stand before they are taken for its own: as it starts the player still gives
// the ones it was listed under, and its own 0.1 s later. And how often one is asked for again for other names, so a
// player that went back and forth between two would not keep the sources busy.
static const NSTimeInterval kNamesSettle = 0.5 * SGLyricsSecond;
static const NSUInteger kAskedAgainMost = 3;
static const NSUInteger kKeptTracks = 40;

// What the switches were called while Musixmatch was the only source; read once, to carry an
// existing install's settings over to the order.
static NSString *const kLegacyMusixmatch = @"spotifyglass.musixmatchLyrics";
static NSString *const kLegacyAllTracks = @"spotifyglass.musixmatchAllTracks";
static NSString *const kLegacyNetEase = @"spotifyglass.neteaseWordTiming";

@implementation SGLyricsLink
@end

@implementation SGLyricsResult
@end

@implementation SGLyricsQuery
@end

@implementation SGLyricsProvider
@end

#pragma mark - the requests the sources share

// The requests lost to the network or to a server too busy to answer, counted by the source they were made for, so a
// walk can tell "this source has no lyrics" from "it could not say" with another source out at the same time. A
// request to a host that is no source's (BiniLyrics' search links to a file host) is counted under @"", for them all.
static NSCountedSet<NSString *> *failures(void) {
    static NSCountedSet<NSString *> *counted;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ counted = [NSCountedSet set]; });
    return counted;
}

static NSString *sourceAt(NSString *host) {
    for (SGLyricsProvider *provider in SGLyricsAllProviders()) {
        for (NSString *domain in provider.domains) {
            if ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]]) return provider.key;
        }
    }
    return @"";
}

NSUInteger SGLyricsFailures(NSString *source) {
    @synchronized (failures()) { return [failures() countForObject:source] + [failures() countForObject:@""]; }
}

BOOL SGLyricsReplyFailed(NSURLResponse *response, NSError *error) {
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    return error || status == 429 || status >= 500;
}

void SGLyricsNoteReply(NSURLResponse *response, NSError *error) {
    if (!SGLyricsReplyFailed(response, error)) return;
    NSURL *url = response.URL ?: error.userInfo[NSURLErrorFailingURLErrorKey];
    NSString *source = sourceAt(url.host);
    @synchronized (failures()) { [failures() addObject:source]; }
}

// The answers that were none though no request was lost: refused, or not in a form the source answers in. Counted as
// the failures are. The walk still goes on without them, but "no lyrics" is not saved to disk on their word.
static NSCountedSet<NSString *> *refusals(void) {
    static NSCountedSet<NSString *> *counted;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ counted = [NSCountedSet set]; });
    return counted;
}

void SGLyricsNoteRefusal(NSString *source) {
    @synchronized (refusals()) { [refusals() addObject:source]; }
}

NSUInteger SGLyricsRefusals(NSString *source) {
    @synchronized (refusals()) { return [refusals() countForObject:source] + [refusals() countForObject:@""]; }
}

NSURL *SGLyricsURL(NSString *base, NSDictionary<NSString *, NSString *> *query) {
    NSURLComponents *url = [NSURLComponents componentsWithString:base];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    [query enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [items addObject:[NSURLQueryItem queryItemWithName:name value:value]];
    }];
    url.queryItems = items;
    return url.URL;
}

static NSMutableURLRequest *requestFor(NSURL *url, NSDictionary<NSString *, NSString *> *headers) {
    if (!url) return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:kTimeout];
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [request setValue:value forHTTPHeaderField:name];
    }];
    return request;
}

// The body whatever the status, and the reply it came with, on the session's own queue so the callers
// below can read it there before they hand the result to the main queue; nil for both when there was none.
static void sendForReply(NSURLRequest *request, void (^done)(NSData *body, NSHTTPURLResponse *response)) {
    if (!request) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, nil); });
        return;
    }
    NSURL *url = request.URL;
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *reply = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        SGLyricsNoteReply(response, error);
        if (error || reply.statusCode >= 400) SGLog(@"lyrics: %@ answered %ld, error %@", url.host, (long)reply.statusCode, SGErrorCode(error));
        if ((reply.statusCode >= 400 && reply.statusCode != 404) || (reply.statusCode == 200 && !data.length)) SGLyricsNoteRefusal(sourceAt(url.host));
        done(data, reply);
    }] resume];
}

static void send(NSURLRequest *request, void (^done)(NSData *body)) {
    sendForReply(request, ^(NSData *body, NSHTTPURLResponse *reply) {
        done(reply.statusCode >= 400 ? nil : body);
    });
}

static id jsonIn(NSData *body, NSURL *from) {
    id root = body.length ? [NSJSONSerialization JSONObjectWithData:body options:0 error:nil] : nil;
    if (body.length && !root) SGLyricsNoteRefusal(sourceAt(from.host));   // a page of a proxy's or a captcha
    return root;
}

static NSString *textIn(NSData *body) {
    return body.length ? [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding] : nil;
}

static void onMain(void (^done)(id), id parsed) {
    dispatch_async(dispatch_get_main_queue(), ^{ done(parsed); });
}

void SGLyricsGetJSONThen(NSURL *url, NSDictionary<NSString *, NSString *> *headers, id (^parse)(id root), void (^done)(id parsed)) {
    send(requestFor(url, headers), ^(NSData *body) {
        onMain(done, parse(jsonIn(body, url)));
    });
}

void SGLyricsGetJSON(NSURL *url, NSDictionary<NSString *, NSString *> *headers, void (^done)(id root)) {
    SGLyricsGetJSONThen(url, headers, ^id(id root) { return root; }, done);
}

void SGLyricsGetJSONReply(NSURL *url, NSDictionary<NSString *, NSString *> *headers, void (^done)(id root, NSHTTPURLResponse *response)) {
    sendForReply(requestFor(url, headers), ^(NSData *body, NSHTTPURLResponse *reply) {
        id root = jsonIn(body, url);
        dispatch_async(dispatch_get_main_queue(), ^{ done(root, reply); });
    });
}

void SGLyricsGetTextThen(NSURL *url, id (^parse)(NSString *text), void (^done)(id parsed)) {
    send(requestFor(url, nil), ^(NSData *body) {
        NSString *text = textIn(body);
        id parsed = parse(text);
        // A page of a proxy's or a captcha, as in jsonIn.
        if (!parsed && [text rangeOfString:@"^\\s*<(!doctype )?html" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].length) SGLyricsNoteRefusal(sourceAt(url.host));
        onMain(done, parsed);
    });
}

void SGLyricsGetText(NSURL *url, void (^done)(NSString *text)) {
    SGLyricsGetTextThen(url, ^id(NSString *text) { return text; }, done);
}

void SGLyricsPostJSON(NSURL *url, NSDictionary<NSString *, NSString *> *headers, id body, void (^done)(id root)) {
    NSData *written = [NSJSONSerialization isValidJSONObject:body]
        ? [NSJSONSerialization dataWithJSONObject:body options:0 error:nil] : nil;
    NSMutableURLRequest *request = written ? requestFor(url, headers) : nil;
    request.HTTPMethod = @"POST";
    request.HTTPBody = written;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    send(request, ^(NSData *answer) {
        onMain(done, jsonIn(answer, url));
    });
}

void SGLyricsPostFormThen(NSURL *url, NSDictionary<NSString *, NSString *> *fields, id (^parse)(NSData *body), void (^done)(id parsed)) {
    NSCharacterSet *plain = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    [fields enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", name, [value stringByAddingPercentEncodingWithAllowedCharacters:plain]]];
    }];
    NSMutableURLRequest *request = requestFor(url, @{@"Content-Type": @"application/x-www-form-urlencoded"});
    request.HTTPMethod = @"POST";
    request.HTTPBody = [[pairs componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    send(request, ^(NSData *body) {
        onMain(done, parse(body));
    });
}

// A pause this long between two lines gets a ♪, so Spotify's page does not hold the last one.
static const NSInteger kBreakMs = 3000;

void SGLyricsPageLines(NSArray<SGKaraokeLine *> *lines, NSArray<NSNumber *> **starts, NSArray<NSString *> **texts) {
    NSMutableArray<NSNumber *> *at = [NSMutableArray array];
    NSMutableArray<NSString *> *said = [NSMutableArray array];
    SGKaraokeLine *last = nil;
    for (SGKaraokeLine *line in lines) {
        if (last && line.start - last.end >= kBreakMs) {
            [at addObject:@(last.end)];
            [said addObject:@"♪"];
        }
        NSString *text = SGKaraokeLineText(line);
        // The backing vocals read on the same line on Spotify's own page, which has one row a line.
        if (line.backing) text = [text stringByAppendingFormat:@" %@", SGKaraokeLineText(line.backing)];
        [at addObject:@(line.start)];
        [said addObject:text];
        last = line;
    }
    if (last) {
        [at addObject:@(last.end)];
        [said addObject:@""];
    }
    *starts = at;
    *texts = said;
}

#pragma mark - which sources there are, and in what order

NSArray<SGLyricsProvider *> *SGLyricsAllProviders(void) {
    static NSArray<SGLyricsProvider *> *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLyricsProvider *(^make)(NSString *, NSString *, NSString *, NSArray<NSString *> *, SGLyricsAsk) =
        ^(NSString *key, NSString *name, NSString *detail, NSArray<NSString *> *domains, SGLyricsAsk ask) {
            SGLyricsProvider *provider = [SGLyricsProvider new];
            provider.key = key;
            provider.name = name;
            provider.detail = detail;
            provider.domains = domains;
            // A source that matches by Spotify's own track id has everything it needs from the
            // start; the rest wait for the player to name the track before they can search.
            provider.needsName = ![key isEqualToString:@"musixmatch"] && ![key isEqualToString:@"amll"] && ![key isEqualToString:SGSpicyLyricsKey];
            provider.untimed = [key isEqualToString:@"genius"];
            provider.ask = ask;
            if (ask == SGLrcLibAsk) provider.askCopies = SGLrcLibCopiesAsk;
            return provider;
        };
        all = @[
            make(@"binilyrics", @"BiniLyrics", @"Apple Music timing, by word or line", @[@"binimum.org", @"lrc.red"], SGBiniLyricsAsk),
            make(@"amll", @"AMLL", @"Community word timing, few songs", @[@"amll.dev"], SGAMLLAsk),
            make(@"musixmatch", @"Musixmatch", @"Spotify's licensed catalog", @[@"musixmatch.com"], SGMusixmatchAsk),
            make(@"unison", @"Unison", @"Hand-timed, few tracks", @[@"unison.boidu.dev"], SGUnisonAsk),
            make(@"netease", @"NetEase", @"Word timing, censored", @[@"music.163.com"], SGNetEaseAsk),
            make(@"lrclib", @"LRCLIB", @"Mostly line timing, some word timing or untimed", @[@"lrclib.net"], SGLrcLibAsk),
            make(SGSpicyLyricsKey, @"Spicy Lyrics", @"Word, line or no timing, your own key", @[@"spicylyrics.org"], SGSpicyLyricsAsk),
            make(@"qqmusic", @"QQ Music", @"Line timing, Chinese catalog", @[@"y.qq.com"], SGQQMusicAsk),
            make(@"kugou", @"KuGou", @"Word timing, Chinese catalog", @[@"kugou.com"], SGKuGouAsk),
            make(@"petitlyrics", @"PetitLyrics", @"Line timing or untimed, Japanese catalog", @[@"petitlyrics.com"], SGPetitLyricsAsk),
            make(SGImportedLRCKey, @"Imported lyrics", @"Your own .lrc and .ttml files", @[], SGImportedLRCAsk),
            make(@"genius", @"Genius", @"Untimed, when no other has lyrics", @[@"genius.com"], SGGeniusAsk),
        ];
    });
    return all;
}

SGLyricsProvider *SGLyricsProviderFor(NSString *key) {
    for (SGLyricsProvider *provider in SGLyricsAllProviders()) {
        if ([provider.key isEqualToString:key]) return provider;
    }
    return nil;
}

// An install from before the order existed keeps what it had: the sources it was using, in the only
// order there was. Nothing is switched on for it that it had not already asked for.
static NSArray<NSString *> *fromLegacyKeys(void) {
    if (!SGFlag(kLegacyMusixmatch, NO)) return @[];
    NSMutableArray<NSString *> *order = [NSMutableArray arrayWithObject:@"musixmatch"];
    if (SGFlag(kLegacyNetEase, NO)) [order addObject:@"netease"];
    return order;
}

// With nothing stored and nothing to carry over, every source is on: the user's own files first, word
// timing ahead of line timing, the Chinese and Japanese catalogs once the rest have missed, and Genius's untimed
// words under everything.
// Spicy Lyrics passes straight on without its key.
static NSArray<NSString *> *defaultOrder(void) {
    return @[SGImportedLRCKey, SGSpicyLyricsKey, @"binilyrics", @"amll", @"musixmatch", @"unison", @"netease", @"lrclib", @"qqmusic", @"kugou", @"petitlyrics", @"genius"];
}

NSArray<NSString *> *SGLyricsOrder(void) {
    id stored = [NSUserDefaults.standardUserDefaults arrayForKey:SGKeyLyricsProviders];
    NSArray *legacy = fromLegacyKeys();
    NSArray *keys = [stored isKindOfClass:NSArray.class] ? stored : legacy.count ? legacy : defaultOrder();
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    for (id key in keys) {
        if ([key isKindOfClass:NSString.class] && SGLyricsProviderFor(key) && ![order containsObject:key]) [order addObject:key];
    }
    return order;
}

@class SGLyricsAsked, SGLyricsWalk;
static SGLRU<NSString *, SGLyricsAsked *> *sg_askedAs;   // by track, of its newest walk
static NSMutableSet<NSString *> *sg_ahead;   // tracks only asked for as the one up next. Main queue
// The walks that stand still for them (SGLyricsPrefetchNext), which no timer or request keeps.
static NSMutableDictionary<NSString *, SGLyricsWalk *> *sg_standing;

void SGLyricsSetOrder(NSArray<NSString *> *keys) {
    // The order is read as each song's lyrics are asked for, but whether any source is on is read at launch: the hooks
    // on Spotify's lyrics requests go in only then (LyricsHook.x).
    SGRestartWillChange(SGKeyLyricsProviders, ^id { return @(SGLyricsOrder().count > 0); });
    NSArray<NSString *> *before = SGLyricsOrder();
    [NSUserDefaults.standardUserDefaults setObject:keys ?: @[] forKey:SGKeyLyricsProviders];
    // What the sources answered in the old order is asked for again in the new one, a song they had nothing for too.
    if (sg_askedAs.count && ![SGLyricsOrder() isEqualToArray:before]) SGLyricsAskEverythingAgain();
}

// With EeveeSpotify injected, its own lyrics answer Spotify's requests and the mod's stand aside: two
// tweaks holding and answering the same request froze Spotify after launch.
BOOL SGLyricsEnabled(void) {
    return SGLyricsOrder().count > 0 && !SGLyricsStandAsideForEevee();
}

#pragma mark - what is known about the track

// The player knows every track it has played by name, which is what every source but Musixmatch
// searches by. The track is looked up by id rather than compared with the one playing now: a lyrics
// request often lands a beat before the player moves on to its track, and comparing then left the
// query nameless. A track the player has not reported starts with nothing, and the first source
// that matches by id fills the rest in.
// Main queue. Small: a name is only needed until the track's walk has started. Not an NSCache, which iOS empties when
// Spotify goes to the background, with songs of a playlist still waiting for their walk.
static SGLRU<NSString *, NSArray<NSString *> *> *sg_names;

void SGLyricsNoteTrackNames(NSString *trackID, NSString *title, NSString *artist) {
    if (!trackID.length || !title.length || !artist.length) return;
    if (!sg_names) sg_names = [[SGLRU alloc] initWithLimit:64];
    [sg_names setObject:@[title, artist] forKey:trackID];
}

static SGLyricsQuery *queryFrom(NSString *trackID, SPTPlayerTrack *track) {
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = trackID;
    query.title = track.trackTitle;
    query.artist = track.artistName;
    NSDictionary<NSString *, NSString *> *metadata = track.metadata;
    // With "every track" on, the metadata hook has just noted Spotify's own verdict and forced has_lyrics on;
    // off, nothing notes it and has_lyrics is Spotify's own.
    id has = metadata[@"has_lyrics"];
    if (has && SGLyricsSpotifyHas(trackID) < 0) SGLyricsNoteSpotifyHas(trackID, [@"true" isEqual:has]);
    id album = metadata[@"album_title"];
    id length = metadata[@"duration"];
    if ([album isKindOfClass:NSString.class]) query.album = album;
    if ([length respondsToSelector:@selector(integerValue)]) query.seconds = [length integerValue] / 1000;
    query.video = [@"video" isEqual:metadata[@"media.type"]];
    // Read as Spotify's own -[NSDictionary spt_metadata_isExplicit] does. A track the player has only the id of has no length either.
    id explicit = metadata[@"is_explicit"];
    query.clean = length && !([explicit respondsToSelector:@selector(boolValue)] && [explicit boolValue]);
    if (metadata) query.mark = [NSString stringWithFormat:@"%@, %@ length", explicit ?: @"not there", length ? @"with a" : @"no"];
    return query;
}

SGLyricsQuery *SGLyricsQueryFor(NSString *trackID) {
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = trackID;
    // A local file is named by its own key: its tags, and the names the user gave it over them.
    NSDictionary *local = SGLocalFileInfo(trackID);
    if (local) {
        query.title = local[@"title"];
        query.artist = local[@"artist"];
        query.album = local[@"album"];
        query.seconds = [local[@"seconds"] integerValue];
        return query;
    }
    SPTPlayerTrack *track = SGKaraokeTrackFor(trackID);
    if (!track) {
        NSArray<NSString *> *names = [sg_names objectForKey:trackID];
        query.title = names.firstObject;
        query.artist = names.lastObject;
        return query;
    }
    return queryFrom(trackID, track);
}

static void learnFrom(SGLyricsQuery *query, SGLyricsResult *result) {
    if (!query.title.length && result.title.length) query.title = result.title;
    if (!query.artist.length && result.artist.length) query.artist = result.artist;
    if (!query.album.length && result.album.length) query.album = result.album;
    if (query.seconds <= 0 && result.seconds > 0) query.seconds = result.seconds;
}

#pragma mark - the walk

// A table that empties when full keeps the playing track's entry, as an SGLRU does.
static void emptyKeepingPlaying(NSMutableDictionary *table) {
    NSString *playing = SGLRUPlaying();
    id keep = playing ? table[playing] : nil;
    [table removeAllObjects];
    if (keep) table[playing] = keep;
}

// Main queue only, except sg_missing, sg_credits and sg_spotifyHas. sg_credits is an SGLRU: past its limit the least
// recently used goes. Not an NSCache, which iOS empties when Spotify goes to the background. sg_kept stays a
// dictionary that empties when full, so a walk forgets its answers at a known point (harness/lyrics-walk relies on it).
static NSMutableDictionary<NSString *, id> *sg_kept;
static NSMutableDictionary<NSString *, NSMutableArray *> *sg_waiting;
static NSMutableSet<NSString *> *sg_missing;
static _Atomic uint64_t sg_missingEpoch = 1;
static SGLRU<NSString *, NSString *> *sg_credits;
// Spotify's own has_lyrics per track, as its metadata said. The player's metadata is read many
// times a second while a list scrolls, so a value already noted costs one lookup and no write. A dictionary, not
// an NSCache: the metadata hook notes a track again only after SGLyricsNotesEmptied, which a silent
// eviction would never call.
static NSMutableDictionary<NSString *, NSNumber *> *sg_spotifyHas;
// Spotify's own words for the last tracks it sent lyrics of, which an answer is held against (isAnotherSong). Main queue.
static SGLRU<NSString *, SGLyricsWordSets *> *sg_spotifyWords;
static const NSUInteger kKeptWords = 20;
static const NSUInteger kNotedTracks = 200;

static void setUp(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sg_kept = [NSMutableDictionary dictionary];
        sg_waiting = [NSMutableDictionary dictionary];
        sg_missing = [NSMutableSet set];
        sg_ahead = [NSMutableSet set];
        sg_standing = [NSMutableDictionary dictionary];
        sg_credits = [[SGLRU alloc] initWithLimit:kKeptTracks];
        sg_askedAs = [[SGLRU alloc] initWithLimit:kNotedTracks];
        sg_spotifyHas = [NSMutableDictionary dictionary];
        sg_spotifyWords = [[SGLRU alloc] initWithLimit:kKeptWords];
    });
}

static void addMissing(NSString *trackID) {
    if (!trackID.length) return;
    @synchronized (sg_missing) {
        if ([sg_missing containsObject:trackID]) return;
        [sg_missing addObject:trackID];
        atomic_fetch_add_explicit(&sg_missingEpoch, 1, memory_order_release);
    }
}

static void removeMissing(NSString *trackID) {
    if (!trackID.length) return;
    @synchronized (sg_missing) {
        if (![sg_missing containsObject:trackID]) return;
        [sg_missing removeObject:trackID];
        atomic_fetch_add_explicit(&sg_missingEpoch, 1, memory_order_release);
    }
}

// Whether the source's lines are better than what the walk already has: any lines beat none, and
// finer timing beats coarser — words timed beat a line's start, which beats plain text. Read off the
// lines themselves, which say how they were really timed, rather than off what the source claimed.
static BOOL betterLines(SGLyricsResult *merged, SGLyricsResult *fresh) {
    if (!fresh.karaokeLines.count) return NO;
    return !merged.karaokeLines.count || SGKaraokeLinesTiming(fresh.karaokeLines) < SGKaraokeLinesTiming(merged.karaokeLines);
}

static NSString *timingName(NSArray<SGKaraokeLine *> *lines) {
    switch (SGKaraokeLinesTiming(lines)) {
        case SGKaraokeTimingWords: return @"word timed";
        case SGKaraokeTimingLine: return @"line timed";
        default: return @"untimed";
    }
}

// The same for the text Spotify's own page shows: any text beats none, timed beats untimed.
static BOOL betterTexts(SGLyricsResult *merged, SGLyricsResult *fresh) {
    if (!fresh.texts.count) return NO;
    return !merged.texts.count || (fresh.synced && !merged.synced);
}

// How long a lyrics request waits for the player to name its track before the walk starts without a
// name. The request routinely lands a few hundred milliseconds before the player reports the track
// it belongs to, and a walk started in that gap passes over every source that searches by name.
static const NSTimeInterval kNameWait = 1.5, kNamePoll = 0.1;

static BOOL named(SGLyricsQuery *query) {
    return query.title.length && query.artist.length;
}

// Whether one name is the other with more artists after it: Spotify joins a track's with ", ".
static BOOL startsWith(NSString *artists, NSString *lead) {
    return [artists isEqualToString:lead] || [artists hasPrefix:[lead stringByAppendingString:@", "]];
}

// Whether what was asked for under these names may be another track than the query's. An artist added or left out is
// not: some of Spotify's places name them all and some the first alone. NO where names are missing.
static BOOL otherNames(NSString *title, NSString *artist, NSInteger seconds, SGLyricsQuery *query) {
    if (!title.length || !artist.length || !named(query)) return NO;
    if (seconds > 0 && query.seconds > 0 && labs(seconds - query.seconds) > 1) return YES;
    return ![title isEqualToString:query.title]
        || !(startsWith(artist, query.artist) || startsWith(query.artist, artist));
}

// The credits that carry links or must show, by their text, as their sources answered. Main queue.
static NSMutableDictionary<NSString *, SGLyricsResult *> *sg_noted;
static const NSUInteger kNotedCredits = 100;

static void noteCredit(SGLyricsResult *result) {
    if (!result.provider.length || !(result.creditRequired || result.creditLinks.count)) return;
    if (!sg_noted) sg_noted = [NSMutableDictionary dictionary];
    if (sg_noted.count >= kNotedCredits) [sg_noted removeAllObjects];
    sg_noted[result.provider] = result;
}

BOOL SGLyricsCreditRequired(NSString *credit) {
    return credit && sg_noted[credit].creditRequired;
}

NSArray<SGLyricsLink *> *SGLyricsCreditLinks(NSString *text) {
    if (!text.length) return nil;
    SGLyricsResult *exact = sg_noted[text];
    if (exact) return exact.creditLinks;
    // The longest credit the text holds, so "Spicy Lyrics, synced by a" is not read as a shorter one.
    SGLyricsResult *found = nil;
    for (NSString *credit in sg_noted) {
        if ([text containsString:credit] && credit.length > found.provider.length) found = sg_noted[credit];
    }
    return found.creditLinks;
}

// The links of a credit as a menu at the credit itself. An edit menu, as a tap elsewhere cannot open a button's menu
// below iOS 17.4.
@interface SGLyricsCreditMenu : NSObject <UIEditMenuInteractionDelegate>
@property (nonatomic, copy) NSArray<SGLyricsLink *> *links;
@property (nonatomic) CGRect target;
@property (nonatomic) UIUserInterfaceStyle style;   // the host's own, given back after
@end

@implementation SGLyricsCreditMenu

- (UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)interaction menuForConfiguration:(UIEditMenuConfiguration *)configuration
               suggestedActions:(NSArray<UIMenuElement *> *)suggested {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (SGLyricsLink *link in self.links) {
        NSURL *url = link.url;
        [actions addObject:[UIAction actionWithTitle:link.title image:nil identifier:nil handler:^(UIAction *action) {
            [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        }]];
    }
    return [UIMenu menuWithChildren:actions];
}

- (CGRect)editMenuInteraction:(UIEditMenuInteraction *)interaction targetRectForConfiguration:(UIEditMenuConfiguration *)configuration {
    return self.target;
}

- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction willDismissMenuForConfiguration:(UIEditMenuConfiguration *)configuration
                   animator:(id<UIEditMenuInteractionAnimating>)animator {
    UIUserInterfaceStyle style = self.style;
    [animator addCompletion:^{
        interaction.view.overrideUserInterfaceStyle = style;
        [interaction.view removeInteraction:interaction];
    }];
}

@end

void SGLyricsOpenCreditLinks(NSArray<SGLyricsLink *> *links, UIView *from) {
    if (!links.count) return;
    if (links.count == 1) {
        [UIApplication.sharedApplication openURL:links.firstObject.url options:@{} completionHandler:nil];
        return;
    }
    // A label takes no touches, and its menu neither: the menu hangs from the first view over it that does.
    UIView *host = from;
    while (!host.userInteractionEnabled && host.superview) host = host.superview;
    if (!host.window) return;
    static char kCreditMenuKey;
    SGLyricsCreditMenu *menu = [SGLyricsCreditMenu new];
    menu.links = links;
    menu.target = [from convertRect:from.bounds toView:host];
    UIEditMenuInteraction *interaction = [[UIEditMenuInteraction alloc] initWithDelegate:menu];
    objc_setAssociatedObject(interaction, &kCreditMenuKey, menu, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // the delegate is weak
    // The menu takes its host's appearance, which outside Spotify's pages is the system's, over lyrics that are dark.
    menu.style = host.overrideUserInterfaceStyle;
    host.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [host addInteraction:interaction];
    CGPoint source = CGPointMake(CGRectGetMidX(menu.target), CGRectGetMinY(menu.target));
    [interaction presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:source]];
}

// One source asked by a walk.
@interface SGLyricsWalkAsk : NSObject
@property (nonatomic, strong) SGLyricsProvider *provider;
@property (nonatomic) BOOL late;       // out longer than kHeadStart, so the next source need not wait for it
@property (nonatomic) BOOL answered;
@property (nonatomic) BOOL failed;     // a request of the source's was lost meanwhile, so nothing may not be no lyrics
@property (nonatomic) BOOL refused;    // or refused (SGLyricsNoteRefusal)
@property (nonatomic, strong) SGLyricsResult *result;
// Found with that many other answers, one more, and those words of Spotify's (isAnotherSong).
@property (nonatomic) NSUInteger heldAgainst;
@property (nonatomic, strong) SGLyricsWordSets *heldBeside;
@property (nonatomic) BOOL another;
@end

@implementation SGLyricsWalkAsk
@end

@class SGLyricsWalk;

// The names a walk asked under, or its saved lyrics were asked for under.
@interface SGLyricsAsked : NSObject
@property (nonatomic, copy) NSString *title, *artist;
@property (nonatomic) NSInteger seconds;
@property (nonatomic) NSUInteger again;   // how many walks the track had before this one for being renamed
@property (nonatomic, weak) SGLyricsWalk *walk;
@end

@implementation SGLyricsAsked
@end

@interface SGLyricsWalk : NSObject
@property (nonatomic, strong) SGLyricsAsked *asked;
@property (nonatomic, copy) NSArray<NSString *> *order;
@property (nonatomic) NSUInteger index;
@property (nonatomic, strong) SGLyricsQuery *query;
// The sources asked so far, in the order they were asked.
@property (nonatomic, strong) NSMutableArray<SGLyricsWalkAsk *> *asks;
// SGLyricsJoinsPair() as the walk began, and neither of the two is the pick. `beside`: the lower of the two, asked with the
// other and not among `asks` until its own turn. `joined`: the two as one answer, `answered` once it is worked out, with no
// result when they do not go together. `partnerOut` and `partnerFailed`: of the two, the first has lines to join and the other is
// still out, or lost its request. The first one's answer is the walk's all the same, and is saved to be asked for again soon.
@property (nonatomic) BOOL joins, partnerOut, partnerFailed;
@property (nonatomic, strong) SGLyricsWalkAsk *beside, *joined;
// What merge() makes of their answers. `ended`: one of them ends the walk, and the asks after it do not count.
// `open` and `failed`: of those that count, one is still out, and one lost a request.
@property (nonatomic, strong) SGLyricsResult *merged;
// `turnedDown`: one was another song's words, so an empty walk is no "no lyrics" to save.
@property (nonatomic) BOOL ended, open, failed, refused, turnedDown;
// An untimed source was left out, as Spotify has lyrics for the track.
@property (nonatomic) BOOL leftToSpotify;
// kHigherWait has begun, and is over with no pick still out.
@property (nonatomic) BOOL waiting, waited;
// kPickWait is over.
@property (nonatomic) BOOL pickWaited;
// The walk's answer is out, and `kept` is what sg_kept has for the track since. Lyrics from a source above that come in
// later can still replace it (takeLate).
@property (nonatomic) BOOL over;
@property (nonatomic, strong) id kept;
// Sources that needed a name the query did not have when their turn came.
@property (nonatomic, strong) NSMutableArray<NSString *> *passedOver;
// The source picked for the track when the walk started, asked first.
@property (nonatomic, copy) NSString *picked;
// The pick was saved under other names than the walk asks by, so nothing from it now may be for want of the right ones.
@property (nonatomic) BOOL pickRenamed;
// The picked source answered with lines, which are the walk's answer however they are timed.
@property (nonatomic) BOOL pickedAnswered;
// The order the walk's answer is saved under (LyricsCache.m), nil when it is not one to save: the walk has a
// pick, its lines are the user's own file's, or they were read from the saved lyrics.
@property (nonatomic, copy) NSString *saveAs;
// Saved lyrics past their time, which stand unless the walk ends with an answer every source had its say in.
@property (nonatomic, strong) SGLyricsResult *expired;
// Timed lines went out to the lyrics view before the walk's end (offerEarly).
@property (nonatomic) BOOL offered;
// Stands still before Musixmatch (SGLyricsPrefetchNext). `limits`: how often kWalkLimit has begun.
@property (nonatomic) BOOL held;
@property (nonatomic) NSUInteger limits;
// The saved lyrics, asked for along with the pick's under `readAs`. `read` runs once they are in.
@property (nonatomic, copy) NSString *readAs;
@property (nonatomic, strong) SGLyricsResult *saved;
@property (nonatomic) BOOL savedIn, savedExpired;
@property (nonatomic, copy) dispatch_block_t read;
// What each source asked said, by key, NSNull for nothing, so the starred words are looked for there first.
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *answers;
@end

@implementation SGLyricsWalk
@end

#pragma mark - another song's words

NSArray<NSString *> *SGLyricsTextsOf(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) [texts addObject:SGKaraokeLineText(line)];
    return texts;
}

static NSArray<NSString *> *textsOf(SGLyricsResult *result) {
    return result.karaokeLines.count ? SGLyricsTextsOf(result.karaokeLines) : result.texts;
}

// Spotify's words for the track, when it is not explicit and they have no strong word, by which its mark would be wrong.
static SGLyricsWordSets *cleanWordsOf(NSString *trackID) {
    SGLyricsWordSets *spotify = trackID ? sg_spotifyWords[trackID] : nil;
    return spotify && !spotify.strong && SGLyricsQueryFor(trackID).clean ? spotify : nil;
}

SGLyricsResult *SGLyricsSpotifyCleanWords(NSString *trackID) {
    NSArray<NSString *> *texts = cleanWordsOf(trackID).texts;
    if (!texts) return nil;
    SGLyricsResult *spotify = [SGLyricsResult new];
    spotify.texts = texts;
    return spotify;
}

// The words of an answer with Spotify's for the strong ones; nil when there is nothing to swap. `unfit` as SGLyricsCleanLines has it.
static SGLyricsResult *cleaned(NSArray<SGKaraokeLine *> *lines, NSArray<NSNumber *> *starts, NSArray<NSString *> *texts, SGLyricsWordSets *of,
                               SGLyricsWordSets *spotify, BOOL *unfit) {
    NSArray<SGKaraokeLine *> *cleanLines = SGLyricsCleanLines(lines, of, spotify, unfit);
    if (*unfit) return nil;
    BOOL textsUnfit = NO;
    NSArray<NSString *> *cleanTexts = SGLyricsCleanTexts(texts, of, spotify, &textsUnfit);
    if (textsUnfit && !lines.count) *unfit = YES;
    if (*unfit || !(cleanLines || cleanTexts || textsUnfit)) return nil;
    SGLyricsResult *clean = [SGLyricsResult new];
    clean.karaokeLines = cleanLines ?: lines;
    clean.starts = starts;
    clean.texts = cleanTexts ?: texts;
    // The page's text, which can be written another way than the lines, is made from them when its own cannot be swapped.
    if (textsUnfit) {
        SGLyricsPageLines(clean.karaokeLines, &starts, &texts);
        clean.starts = starts;
        clean.texts = texts;
    }
    clean.wordSets = [SGLyricsWordSets setsOf:textsOf(clean)];
    return clean;
}

// The backing vocals, which are not in the word sets.
static NSArray<SGKaraokeLine *> *backingOf(NSArray<SGKaraokeLine *> *lines) {
    NSMutableArray<SGKaraokeLine *> *backing = [NSMutableArray array];
    for (SGKaraokeLine *line in lines) if (line.backing) [backing addObject:line.backing];
    return backing;
}

// Puts back the spaces NetEase's lines have lost and its own plain text could not give, from Spotify's words once they are known; for
// saved lyrics also from the page's text, which can be another source's.
static void mendSpaces(NSString *trackID, SGLyricsResult *result) {
    SGLyricsWordSets *spotify = trackID ? sg_spotifyWords[trackID] : nil;
    if (![result.provider hasSuffix:@"NetEase"] || (spotify ? result.spacedBy == spotify : !result.unspaced)) return;
    NSArray<SGKaraokeLine *> *shown = result.karaokeLines, *given = result.givenLines ?: shown;
    NSArray<SGKaraokeLine *> *lines = given, *full = result.fullLines;
    BOOL whole = result.unspaced;
    for (NSArray<NSString *> *texts in @[whole ? result.texts ?: @[] : @[], spotify.texts ?: @[]]) {
        if (!texts.count) continue;
        lines = SGKaraokeSpacedLines(lines, texts, whole) ?: lines;
        if (full) full = SGKaraokeSpacedLines(full, texts, whole) ?: full;
    }
    result.spacedBy = spotify;
    if (spotify) result.unspaced = NO;
    if (lines == given && full == result.fullLines) return;
    // The page's text is mostly made from the lines.
    NSMutableDictionary<NSString *, NSString *> *spaced = [NSMutableDictionary dictionary];
    void (^note)(NSArray<SGKaraokeLine *> *, NSArray<SGKaraokeLine *> *) = ^(NSArray<SGKaraokeLine *> *was, NSArray<SGKaraokeLine *> *is) {
        for (NSUInteger i = 0; i < was.count; i++) if (was[i] != is[i]) spaced[SGKaraokeLineText(was[i])] = SGKaraokeLineText(is[i]);
    };
    note(given, lines);
    note(result.fullLines, full);
    NSArray<NSString *> *(^page)(NSArray<NSString *> *) = ^NSArray<NSString *> *(NSArray<NSString *> *texts) {
        NSMutableArray<NSString *> *all = [NSMutableArray array];
        for (NSString *text in texts) [all addObject:spaced[text] ?: text];
        return texts ? all : nil;
    };
    BOOL filled = shown == result.fullLines;
    if (result.givenLines) result.givenLines = lines;
    if (full) result.fullLines = full;
    result.karaokeLines = filled ? full : lines;
    result.texts = page(result.texts);
    result.givenTexts = page(result.givenTexts);
    result.fullTexts = page(result.fullTexts);
    // They were worked out from the lines as they were.
    result.wordSets = result.cleanedBy = result.comparedWith = nil;
    result.clean = nil;
    result.explicitVersion = result.anotherSong = NO;
    SGLog(@"lyrics: put back the spaces %@ lost in %@", result.provider, trackID);
    SGLyricsCacheSaveSpaces(trackID, given, result);
    SGKaraokeTakeWords(trackID, shown, result.karaokeLines);
}

void SGLyricsPrepareWords(NSString *trackID, SGLyricsResult *result, void (^then)(void)) {
    setUp();
    mendSpaces(trackID, result);
    SGLyricsWordSets *sets = result.wordSets, *spotify = trackID ? sg_spotifyWords[trackID] : nil;
    BOOL users = result.own || result.linked;
    NSArray<NSString *> *said = sets || users ? nil : textsOf(result);
    if (users || !(sets || said.count)) {
        then();
        return;
    }
    NSArray<SGKaraokeLine *> *lines = result.givenLines ?: result.karaokeLines;
    BOOL compares = spotify && result.cleanedBy != spotify;
    // What the player knows of the track can come later, and is looked at then.
    SGLyricsQuery *query = compares && !spotify.strong ? SGLyricsQueryFor(trackID) : nil;
    if (query && !(query.mark && query.seconds)) compares = NO;
    if (compares && (!cleanWordsOf(trackID) || (sets && !sets.strong && !backingOf(lines).count))) {
        result.cleanedBy = spotify;
        result.clean = nil;
        result.explicitVersion = compares = NO;
    }
    if (sets && !compares) {
        then();
        return;
    }
    NSArray<NSString *> *texts = result.givenTexts ?: result.texts;
    NSArray<NSNumber *> *starts = result.starts;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SGLyricsWordSets *of = sets ?: [SGLyricsWordSets setsOf:said];
        BOOL unfit = NO;
        SGLyricsResult *clean = compares && (of.strong || [SGLyricsWordSets setsOf:SGLyricsTextsOf(backingOf(lines))].strong) ? cleaned(lines, starts, texts, of, spotify, &unfit) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            result.wordSets = of;
            if (compares) {
                result.cleanedBy = spotify;
                result.clean = clean;
                result.explicitVersion = unfit;
                if (clean) SGLog(@"lyrics: %@ can have Spotify's words for the strong ones of %@", trackID, result.provider ?: @"a source");
            }
            SGLyricsPrepareWords(trackID, result, then);   // Spotify's words can have come in meanwhile
        });
    });
}

// What a walk takes of an answer: its words as the source gave them, as one that a source keeps can have had them filled in as a pick,
// but for those swapped for Spotify's.
static NSArray<SGKaraokeLine *> *linesOf(SGLyricsResult *result) {
    return result.clean ? result.clean.karaokeLines : result.givenLines ?: result.karaokeLines;
}

static NSArray<NSString *> *pageOf(SGLyricsResult *result) {
    return result.clean ? result.clean.texts : result.givenTexts ?: result.texts;
}

// Whether the source sent another song's words for the track: next to nothing of them is in Spotify's own. When Spotify's
// are not known, or the two cannot be compared, the answer counts. So it does when Spotify's are found to be the wrong ones. The
// explicit version of a track that is not counts when its words could be swapped.
BOOL SGLyricsIsAnotherSong(NSString *trackID, SGLyricsResult *result) {
    setUp();
    SGLyricsWordSets *spotify = trackID ? sg_spotifyWords[trackID] : nil;
    SGLyricsResult *kept = trackID && [sg_kept[trackID] isKindOfClass:SGLyricsResult.class] ? sg_kept[trackID] : nil;
    if (!spotify || !result.wordSets || result.agreed || kept.agreed) return NO;
    if (result.explicitVersion && result.cleanedBy == spotify) return YES;
    if (result.comparedWith != spotify) {
        result.comparedWith = spotify;
        result.anotherSong = SGLyricsAreOtherSongs(result.wordSets, spotify);
    }
    return result.anotherSong;
}

// The same for one a walk asked. Two sources that agree with each other outweigh Spotify's words, or a third source where there
// are none of Spotify's; one alone would not say which of two is wrong. Musixmatch has no say against Spotify, whose words it
// most likely supplies. A pick and the user's own file always count.
static BOOL isAnotherSong(SGLyricsWalk *walk, SGLyricsWalkAsk *ask) {
    SGLyricsResult *result = ask.result;
    NSString *trackID = walk.query.trackID, *key = ask.provider.key;
    if (!result.wordSets || ([key isEqualToString:walk.picked] && [key isEqualToString:SGLyricsChosenSource(trackID)])) return NO;
    SGLyricsWordSets *spotify = sg_spotifyWords[trackID];
    if (spotify && !SGLyricsIsAnotherSong(trackID, result)) return NO;
    // However many sources agree on them.
    if (spotify && result.explicitVersion) {
        if (ask.heldBeside != spotify) SGLog(@"lyrics: %@ has the explicit version for %@ and it cannot be swapped, not taken", key, trackID);
        ask.heldBeside = spotify;
        return YES;
    }
    NSMutableArray<SGLyricsWordSets *> *others = [NSMutableArray array];
    for (SGLyricsWalkAsk *each in walk.asks) {
        if (each != ask && each.result.wordSets && !(spotify && [each.provider.key isEqualToString:@"musixmatch"])) [others addObject:each.result.wordSets];
    }
    if (ask.heldAgainst == others.count + 1 && ask.heldBeside == spotify) return ask.another;
    ask.heldAgainst = others.count + 1;
    ask.heldBeside = spotify;
    ask.another = spotify != nil;
    if (spotify) {
        if (![key isEqualToString:@"musixmatch"]) for (SGLyricsWordSets *each in others) {
            if (!SGLyricsAreOneSong(result.wordSets, each)) continue;
            result.agreed = YES;
            ask.another = NO;
        }
    } else {
        for (SGLyricsWordSets *each in others) {
            if (!SGLyricsAreOtherSongs(result.wordSets, each)) {
                ask.another = NO;
                break;
            }
            for (SGLyricsWordSets *third in others) ask.another |= third != each && SGLyricsAreOneSong(each, third);
        }
    }
    if (ask.another) SGLog(@"lyrics: %@ has another song's words for %@, not taken", key, trackID);
    return ask.another;
}

#pragma mark - two sources joined

static NSString *const kWordsKey = @"musixmatch", *const kTimesKey = @"netease";

BOOL SGLyricsJoinsPair(void) {
    if (!SGFlag(SGKeyLyricsJoinPair, NO)) return NO;
    NSArray<NSString *> *order = SGLyricsOrder();
    return [order containsObject:kWordsKey] && [order containsObject:kTimesKey];
}

// The other of the two sources, nil for any other key.
static NSString *partnerOf(NSString *key) {
    return [key isEqualToString:kWordsKey] ? kTimesKey : [key isEqualToString:kTimesKey] ? kWordsKey : nil;
}

static SGLyricsWalkAsk *askOf(SGLyricsWalk *walk, NSString *key) {
    if ([walk.beside.provider.key isEqualToString:key]) return walk.beside;
    for (SGLyricsWalkAsk *ask in walk.asks) if ([ask.provider.key isEqualToString:key]) return ask;
    return nil;
}

// What the source gave for the join: Musixmatch lines of any timing, NetEase ones with words timed. nil for none, and
// for another song's words. Read from `answers`, as takeLate() can take an answer off its ask.
static NSArray<SGKaraokeLine *> *linesToJoin(SGLyricsWalk *walk, NSString *key) {
    id said = walk.answers[key];
    if (![said isKindOfClass:SGLyricsResult.class] || [said instrumental] || isAnotherSong(walk, askOf(walk, key))) return nil;
    NSArray<SGKaraokeLine *> *lines = [said givenLines] ?: [said karaokeLines];
    if ([key isEqualToString:kTimesKey] && SGKaraokeLinesTiming(lines) != SGKaraokeTimingWords) return nil;
    return lines.count ? lines : nil;
}

static void after(NSTimeInterval seconds, dispatch_block_t work) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

// Whether Spicy Lyrics was asked and refuses the user's key. Its answer was no answer then, and lyrics saved without it
// would stand once the key works.
static BOOL spicyRefused(SGLyricsWalk *walk) {
    if (!SGSpicyLyricsRefused()) return NO;
    for (SGLyricsWalkAsk *ask in walk.asks) if ([ask.provider.key isEqualToString:SGSpicyLyricsKey]) return YES;
    return NO;
}

static const NSTimeInterval kAskAgain = 24 * 3600;

// Saves the walk's lyrics. They stand for a day when the partner's are missing or a source above them could not say: a better
// one may only have been busy, but the song is not to be asked for at every play while it is.
static void saveLyrics(SGLyricsWalk *walk, SGLyricsResult *lyrics) {
    if (!walk.saveAs || spicyRefused(walk)) return;
    // The merged answer names its source and no more; the credit's links and whether it must show are
    // noted by its text, in memory, so they go into the file with the lines.
    // shortcut: the page text's own credit, when another source gave it, is saved by name only; save both when a source with links answers text alone.
    SGLyricsResult *credit = sg_noted[lyrics.provider ?: @""];
    lyrics.creditLinks = credit.creditLinks;
    lyrics.creditRequired = credit.creditRequired;
    lyrics.title = walk.asked.title;
    lyrics.artist = walk.asked.artist;
    lyrics.seconds = walk.asked.seconds;
    lyrics.askAgain = walk.partnerOut || walk.partnerFailed || walk.failed ? [NSDate dateWithTimeIntervalSinceNow:kAskAgain] : nil;
    SGLyricsCacheSave(walk.query.trackID, walk.saveAs, lyrics);
}

// Untimed text found while a source could not say is not worth a day.
static BOOL timed(SGLyricsResult *lyrics) {
    return lyrics.karaokeLines.count && SGKaraokeLinesTiming(lyrics.karaokeLines) != SGKaraokeTimingNone;
}

// Whether saved lyrics that stand for a day only are still the best known: their own source could not say this time. Else the
// walk's answer has been held against it, or comes from one above it.
static BOOL standsUnsure(SGLyricsWalk *walk, SGLyricsResult *saved) {
    for (SGLyricsWalkAsk *ask in walk.asks) {
        if ((ask.failed || ask.refused) && [saved.provider containsString:ask.provider.name]) return YES;
    }
    return NO;
}

// Musixmatch's community translations are not waited for here: the lines take them as they are kept
// for the lyrics view (Shared/Lyrics/KaraokeSource.x), whichever source won, Spotify included.
static void finish(SGLyricsWalk *walk) {
    walk.over = YES;
    SGLyricsQuery *query = walk.query;
    SGLyricsResult *merged = walk.merged;
    NSString *trackID = query.trackID;
    SGLyricsResult *lyrics = merged.karaokeLines.count || merged.texts.count ? merged : nil;
    // A walk that ends with nothing is only an answer when every source got to search. One that passed a
    // source over for want of a name asked it nothing, and keeping that as "no lyrics" would stick to the
    // track: every later request would get the kept nil, and the lyrics card would be taken off the track
    // for the rest of the session. The same goes for a walk during which a request failed: a busy
    // server's 503 read as "no lyrics" hid a track's lyrics until Spotify was restarted. A source that is still
    // out has not said either.
    BOOL everyoneAsked = !walk.passedOver.count;
    BOOL failed = walk.failed || walk.open;
    // An answer every source had its say in. One found while a request failed or a source went unasked may
    // be the lesser one: it does not replace saved lyrics, and is saved for a day (saveLyrics) or not at all.
    BOOL sure = lyrics && everyoneAsked && !failed;
    if (!walk.expired.picked && SGLyricsIsAnotherSong(trackID, walk.expired)) walk.expired = nil;
    if (walk.expired.askAgain && !walk.expired.picked && everyoneAsked && !walk.open && timed(lyrics) && !standsUnsure(walk, walk.expired)) walk.expired = nil;
    // A pick's answer, or the user's own file for the track, is what the walk was for: saved lyrics never stand over it.
    if (walk.expired && !sure && !walk.pickedAnswered) {
        SGLog(@"lyrics: %@ keeps its saved lyrics, the sources asked again had nothing sure", trackID);
        lyrics = walk.expired;
        noteCredit(lyrics);
        if (everyoneAsked && !walk.open && walk.saveAs && !spicyRefused(walk)) {
            SGLyricsCacheAskLater(trackID, walk.saveAs, [NSDate dateWithTimeIntervalSinceNow:kAskAgain]);
        }
        // The pick's own saved lyrics are the pick's answer while it is one, and else only stand in.
        walk.pickedAnswered = lyrics.picked = lyrics.picked && walk.picked && [walk.picked isEqualToString:SGLyricsChosenSource(trackID)];
    }
    id picked = SGLyricsChosenSource(trackID) ? sg_kept[trackID] : nil;
    if (walk.pickedAnswered) {
        SGLyricsKeepChosen(trackID, lyrics);
    } else if ([picked isKindOfClass:SGLyricsResult.class] && [(SGLyricsResult *)picked picked]) {
        // A source was picked from the player's ⋯ while the walk ran: the pick stands, and the walk's answer
        // is what Automatic puts back. Not when the walk began with a pick of its own: that one was asked
        // first and may have answered, so the walk never learned what the order would choose.
        if (!walk.picked) SGLyricsNoteOrderChoice(trackID, lyrics);
        lyrics = picked;
    } else if (lyrics || (everyoneAsked && !failed) || (merged.instrumental && !walk.open)) {
        // Instrumental is the answer once every source above the one that said it has answered.
        // With a pick whose request failed, the walk's answer is kept, but not as the pick's: it weighs
        // against Spotify's own lines as any walk's does, and the next walk asks the pick first again.
        if (sg_kept.count >= kKeptTracks) emptyKeepingPlaying(sg_kept);
        sg_kept[trackID] = lyrics ?: NSNull.null;
        if (lyrics) removeMissing(trackID);
        else addMissing(trackID);
        if (sure || (lyrics != walk.expired && everyoneAsked && !walk.open && timed(lyrics))) {
            saveLyrics(walk, lyrics);
        } else if (!lyrics && everyoneAsked && !failed && !walk.refused && !walk.turnedDown && walk.saveAs && walk.asked.seconds > 0 && !spicyRefused(walk)) {
            // Without the song's length NetEase cannot be asked, and the others may pass over a song that is it. A source can
            // give the length, but some were asked before that.
            SGLyricsResult *none = [SGLyricsResult new];
            none.title = walk.asked.title;
            none.artist = walk.asked.artist;
            none.seconds = walk.asked.seconds;
            SGLyricsCacheSaveNone(trackID, walk.saveAs, none, walk.leftToSpotify);
        }
    }
    walk.kept = sg_kept[trackID];
    SGLog(@"lyrics: %@ ends with %@", trackID, lyrics
          ? [NSString stringWithFormat:@"%lu %@ lines from %@, %lu page lines",
             (unsigned long)lyrics.karaokeLines.count, timingName(lyrics.karaokeLines),
             lyrics.provider, (unsigned long)lyrics.texts.count]
          : everyoneAsked && failed ? @"nothing, a request failed or a source was still out; not kept, so the next request asks again"
          : everyoneAsked ? @"nothing"
          : [NSString stringWithFormat:@"nothing, %@ never knowing its name; not kept, so the next request asks again",
             [walk.passedOver componentsJoinedByString:@", "]]);
    // A saved answer. What the walk put together has the words already.
    if (!lyrics.picked && !walk.pickedAnswered) SGLyricsTakeClean(trackID, lyrics);
    // Before the answer goes out, so who saves it can wait for the words; none is in before this has returned.
    // Those of the track up next wait until it plays, as Musixmatch may be asked for them.
    if (![sg_ahead containsObject:trackID]) SGLyricsFillWords(trackID, lyrics, query, walk.answers);
    else sg_standing[trackID] = walk;   // for its answers then
    NSArray *waiting = sg_waiting[trackID];
    [sg_waiting removeObjectForKey:trackID];
    for (void (^done)(SGLyricsResult *) in waiting) done(lyrics);
}

// Whether these are lyrics the walk looks no further than. It stops at the first timed answer, or with Prefer
// word-by-word timing at the first with words timed.
static BOOL settled(SGLyricsResult *merged) {
    if (!(merged.synced && merged.texts.count && merged.karaokeLines.count)) return NO;
    if (!SGFlag(SGKeyLyricsPreferWordTiming, NO)) return YES;
    return SGKaraokeLinesTiming(merged.karaokeLines) == SGKaraokeTimingWords;
}

// Puts one source's answer with what those before it had. YES when it ends the walk: the lyrics are settled, or the
// source is the one picked for the track, or the lines are the user's own.
static BOOL take(SGLyricsWalk *walk, SGLyricsWalkAsk *ask) {
    SGLyricsResult *merged = walk.merged, *fresh = ask.result;
    SGLyricsProvider *provider = ask.provider;
    if (fresh.instrumental) {
        merged.instrumental = YES;
        return YES;
    }
    BOOL own = [provider.key isEqualToString:SGImportedLRCKey];
    // The pick stands timed or not, so a timed source lower in the order cannot replace it. A pick made while
    // the walk runs is left to finish, which keeps the order's answer for Automatic.
    BOOL pick = [provider.key isEqualToString:walk.picked] && [walk.picked isEqualToString:SGLyricsChosenSource(walk.query.trackID)];
    // The user's own timed file is the answer too: Prefer word-by-word timing looks past the sources' line timing,
    // not past lyrics the user imported for the song (#111). Below a source as finely timed, the order still wins.
    BOOL imported = fresh.synced && own && betterLines(merged, fresh);
    // A file linked to the track, or naming it by its Spotify id, stands over everything as a pick does.
    BOOL linked = fresh.linked && own;
    if (fresh.karaokeLines.count && (pick || linked || imported)) {
        if (!fresh.provider) fresh.provider = provider.name;
        walk.merged = fresh;
        walk.pickedAnswered = pick || linked;
        return YES;
    }
    if (betterLines(merged, fresh)) {
        merged.karaokeLines = linesOf(fresh);
        merged.own |= fresh.own;
        merged.wordSets = fresh.clean.wordSets ?: fresh.wordSets;
        merged.cleanedBy = fresh.cleanedBy;
        merged.agreed = fresh.agreed;
        merged.wordTimed = fresh.wordTimed;
        merged.provider = fresh.provider ?: provider.name;
    }
    if (betterTexts(merged, fresh)) {
        merged.starts = fresh.clean.starts ?: fresh.starts;
        merged.texts = pageOf(fresh);
        merged.own |= fresh.own;
        merged.synced = fresh.synced;
        if (!merged.provider) merged.provider = fresh.provider ?: provider.name;
        if (!merged.wordSets) {
            merged.wordSets = fresh.clean.wordSets ?: fresh.wordSets;
            merged.cleanedBy = fresh.cleanedBy;
        }
        // Spotify's page names the source of its own text, which can be another than the lines'.
        merged.pageProvider = fresh.provider ?: provider.name;
    }
    return settled(merged);
}

// The answers put together in the order the sources were asked, from the start each time, so the best is the same
// whichever came in first: the finest timed lines, and the first in the order among equals.
static void merge(SGLyricsWalk *walk) {
    walk.merged = [SGLyricsResult new];
    walk.ended = walk.open = walk.failed = walk.refused = walk.turnedDown = walk.pickedAnswered = walk.partnerOut = walk.partnerFailed = NO;
    BOOL joins = walk.joins;
    for (SGLyricsWalkAsk *ask in walk.asks) {
        NSString *partner = joins ? partnerOf(ask.provider.key) : nil;
        if (partner) joins = NO;   // at the place of the first of the two
        if (!ask.answered) {
            walk.open = YES;
            if (!ask.result) continue;   // else what it has so far
        }
        if (partner && linesToJoin(walk, ask.provider.key)) {
            SGLyricsWalkAsk *other = askOf(walk, partner);
            walk.partnerOut = other && !other.answered;
            walk.partnerFailed = other.failed || other.refused;
            // The two are joined as they came, and the joined lines have their words swapped.
            SGLyricsResult *both = walk.joined.result;
            BOOL counts = both && !(both.explicitVersion && SGLyricsIsAnotherSong(walk.query.trackID, both));
            if (counts && linesToJoin(walk, partner) && take(walk, walk.joined)) {
                walk.ended = YES;
                return;
            }
        }
        if (ask.failed) walk.failed = YES;
        if (ask.refused) walk.refused = YES;
        if (isAnotherSong(walk, ask)) {
            walk.turnedDown = YES;
            continue;
        }
        if (take(walk, ask)) {
            walk.ended = YES;
            return;
        }
    }
}

// Whether the source picked for the track, and still the pick, has not answered yet and is to be waited for.
static BOOL pickIsOut(SGLyricsWalk *walk) {
    if (walk.pickWaited) return NO;
    for (SGLyricsWalkAsk *ask in walk.asks) {
        if (!ask.answered && [ask.provider.key isEqualToString:walk.picked]) return [walk.picked isEqualToString:SGLyricsChosenSource(walk.query.trackID)];
    }
    return NO;
}

static void proceed(SGLyricsWalk *walk);

// Whether the track's answer is still the one this walk ended with: no pick, no newer walk and no Fetch Lyrics Again since.
static BOOL stands(SGLyricsWalk *walk) {
    NSString *trackID = walk.query.trackID;
    return sg_askedAs[trackID] == walk.asked && !sg_waiting[trackID] && sg_kept[trackID] == walk.kept;
}

// A source answered after the walk's end. It changes what is kept only for something the user sees: the pick's lyrics,
// lines timed finer than the kept ones, or lines or page text where there were none. Lines timed no finer are let go
// whatever the order says, so the lyrics page, the lock screen and the menu do not come to name different sources in
// mid-song.
static void takeLate(SGLyricsWalk *walk, SGLyricsWalkAsk *ask) {
    NSString *trackID = walk.query.trackID;
    SGLyricsResult *kept = [walk.kept isKindOfClass:SGLyricsResult.class] ? walk.kept : nil, *fresh = ask.result;
    if (kept.picked && !SGLyricsChosenSource(trackID)) {
        // The pick's saved lyrics stood until its source said that it has none: the order's answer goes in their place, or
        // they stay as any saved ones do.
        kept.picked = NO;
        merge(walk);
        if (!walk.merged.karaokeLines.count) return;
        walk.expired = nil;
        finish(walk);
        SGLyricsResult *lyrics = [walk.kept isKindOfClass:SGLyricsResult.class] ? walk.kept : nil;
        if (lyrics != kept) SGLyricsShow(trackID, lyrics.provider, lyrics.karaokeLines);
        return;
    }
    if (kept.picked && ![ask.provider.key isEqualToString:walk.picked]) return;
    if (isAnotherSong(walk, ask)) return;
    merge(walk);
    // A source below one that ends the walk does not count in the merge, however finely it is timed.
    BOOL merged = walk.merged.karaokeLines == linesOf(fresh);
    BOOL lines = walk.pickedAnswered || (merged && betterLines(kept, fresh));
    if (!lines) {
        // Without its lines, for this merge and for those of the sources still out.
        ask.result = nil;
        if (!fresh.texts.count || kept.texts.count) return;
        SGLyricsResult *text = ask.result = [SGLyricsResult new];
        text.provider = fresh.provider;
        text.starts = fresh.clean.starts ?: fresh.starts;
        text.texts = pageOf(fresh);
        text.synced = fresh.synced;
        text.own = fresh.own;
        merge(walk);
    }
    id before = walk.kept;
    finish(walk);
    SGLyricsResult *lyrics = walk.kept;
    if (lyrics == before || !lines) return;   // saved lyrics can still stand over an answer that is not sure
    if (lyrics.picked) {
        SGLyricsShow(trackID, lyrics.provider, lyrics.karaokeLines);
        return;
    }
    NSArray<SGKaraokeLine *> *shown = SGKaraokeLinesForTrack(trackID);
    if (shown.count && SGKaraokeLinesTiming(shown) < SGKaraokeLinesTiming(lyrics.karaokeLines)) return;
    SGLyricsSetCredit(trackID, lyrics.provider);
    SGKaraokeKeepLines(trackID, lyrics.karaokeLines);
}

// One of the two answered after the walk's end and what shows stays. The file gets what the next walk would show: the joined
// lines when there are any, though timed no finer than the shown ones, or the shown lyrics, now that both have had their say.
static void saveLate(SGLyricsWalk *walk, SGLyricsResult *joined) {
    SGLyricsResult *kept = [walk.kept isKindOfClass:SGLyricsResult.class] ? walk.kept : nil;
    walk.joined.result = joined;
    merge(walk);
    walk.joined.result = nil;
    SGLyricsResult *lyrics = joined && walk.merged.karaokeLines == linesOf(joined) ? walk.merged : kept;
    if (!lyrics || kept.picked || lyrics == walk.expired || walk.passedOver.count || walk.open || (walk.failed && !timed(lyrics))) return;
    saveLyrics(walk, lyrics);
}

// A pick that times words but has no page text gets the page lines made from its own.
static void addPageLines(SGLyricsResult *result) {
    if (result.texts.count || !result.karaokeLines.count) return;
    NSArray<NSNumber *> *starts;
    NSArray<NSString *> *texts;
    SGLyricsPageLines(result.karaokeLines, &starts, &texts);
    result.starts = starts;
    result.texts = texts;
    result.synced = SGKaraokeLinesTiming(result.karaokeLines) != SGKaraokeTimingNone;
}

// Joins the two sources once both have answered, off the main thread, and puts the walk on with it. `ask` is the one that
// answered last. When the walk is over its own answer waits for the join, which has its lines and more. NO when there is
// nothing to join.
static BOOL join(SGLyricsWalk *walk, SGLyricsWalkAsk *ask) {
    if (!walk.joins || walk.joined || !partnerOf(ask.provider.key)) return NO;
    NSArray<SGKaraokeLine *> *timed = linesToJoin(walk, kTimesKey), *words = linesToJoin(walk, kWordsKey);
    if (!timed || !words) return NO;
    SGLyricsWalkAsk *joined = walk.joined = [SGLyricsWalkAsk new];
    joined.provider = askOf(walk, kTimesKey).provider;
    NSString *provider = [NSString stringWithFormat:@"%@ + %@", SGLyricsProviderFor(kWordsKey).name, SGLyricsProviderFor(kTimesKey).name];
    // Copies, as the lines shown can be given their translations meanwhile.
    timed = [[NSArray alloc] initWithArray:timed copyItems:YES];
    words = [[NSArray alloc] initWithArray:words copyItems:YES];
    BOOL clean = SGLyricsQueryFor(walk.query.trackID).clean;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SGLyricsResult *result = [SGLyricsResult new];
        result.karaokeLines = SGLyricsJoinedLines(timed, words, clean);
        result.provider = provider;
        result.wordTimed = YES;
        addPageLines(result);
        BOOL lines = result.karaokeLines.count > 0;
        void (^take)(void) = ^{
            joined.answered = YES;
            if (lines) joined.result = result;
            SGLog(@"lyrics: %@ %@", walk.query.trackID, lines ? @"has Musixmatch's words on NetEase's timing" : @"is not joined, Musixmatch and NetEase have too little in common");
            if (!walk.over) {
                proceed(walk);
            } else if (stands(walk)) {
                id before = walk.kept;
                if (lines || ask != walk.beside) takeLate(walk, lines ? joined : ask);
                if (walk.kept == before) saveLate(walk, lines ? result : nil);
            }
        };
        dispatch_async(dispatch_get_main_queue(), ^{ SGLyricsPrepareWords(walk.query.trackID, result, take); });
    });
    return YES;
}

static BOOL askBeside(SGLyricsWalk *walk, NSString *key);

// What a source has, whole or so far. Whether it is another song's, and any other's, is judged afresh.
static void takeResult(SGLyricsWalk *walk, SGLyricsWalkAsk *ask, SGLyricsResult *fresh) {
    ask.result = fresh;
    for (SGLyricsWalkAsk *each in walk.asks) each.heldAgainst = 0;
}

// Whether a walk for the track up next is not to come to this source yet: Musixmatch, or the one its words are joined with, whose
// answer could end the walk without them. While Musixmatch is paused it is sent nothing.
static BOOL holdsBefore(SGLyricsWalk *walk, NSString *key) {
    if (![sg_ahead containsObject:walk.query.trackID] || SGMusixmatchQuiet()) return NO;
    return [key isEqualToString:kWordsKey] || (walk.joins && partnerOf(key));
}

static void sendAsk(SGLyricsWalk *walk, SGLyricsWalkAsk *ask) {
    SGLyricsQuery *query = walk.query;
    SGLyricsProvider *provider = ask.provider;
    NSString *key = provider.key;
    NSUInteger failures = SGLyricsFailures(key), refusals = SGLyricsRefusals(key);
    void (^take)(SGLyricsResult *, BOOL, BOOL) = ^(SGLyricsResult *fresh, BOOL failed, BOOL refused) {
        if (walk.over && !stands(walk)) return;
        ask.answered = YES;
        takeResult(walk, ask, fresh);
        ask.failed = failed;
        ask.refused = refused;
        learnFrom(query, fresh);
        noteCredit(fresh);
        BOOL lyrics = fresh.karaokeLines.count || fresh.texts.count;
        if (lyrics) walk.answers[key] = fresh;
        else if (!ask.failed) walk.answers[key] = NSNull.null;
        if (lyrics && [key isEqualToString:SGImportedLRCKey]) walk.saveAs = nil;
        if (fresh.instrumental) SGLog(@"lyrics: %@ is instrumental, by %@", query.trackID, key);
        // Instrumental counts as no lines here; a failed request does not, as the server may only be busy.
        if ([key isEqualToString:walk.picked] && [key isEqualToString:SGLyricsChosenSource(query.trackID)]) {
            if (fresh.karaokeLines.count) {
                addPageLines(fresh);
                SGLyricsResult *names = [SGLyricsResult new];
                names.title = walk.asked.title;
                names.artist = walk.asked.artist;
                names.seconds = walk.asked.seconds;
                SGLyricsCacheSavePick(query.trackID, key, fresh, names);
            } else if (!ask.failed) {
                SGLyricsDropChoice(query.trackID, key);
                BOOL keyless = [key isEqualToString:SGSpicyLyricsKey] && (SGSpicyLyricsRefused() || !SGSpicyLyricsKeySet());
                if (!ask.refused && !keyless && !walk.pickRenamed) SGLyricsCachePickMissed(query.trackID, key);
            }
        }
        // Musixmatch's answer can bring the song's length, which NetEase could not be asked without. When that one has answered
        // by the time this returns, it has put the walk on.
        if (!walk.over && linesToJoin(walk, key) && askBeside(walk, key)) return;
        BOOL joining = join(walk, ask);
        if (!walk.over) {
            proceed(walk);
        } else if (!joining) {
            id before = walk.kept;
            if (ask != walk.beside) takeLate(walk, ask);
            if (walk.joins && partnerOf(key) && walk.kept == before) saveLate(walk, nil);
        }
    };
    void (^soFar)(SGLyricsResult *) = ^(SGLyricsResult *fresh) {
        if (!fresh.provider) fresh.provider = provider.name;
        SGLyricsPrepareWords(query.trackID, fresh, ^{
            if (walk.over || ask.answered) return;
            takeResult(walk, ask, fresh);
            proceed(walk);
        });
    };
    // A pick's answer ends the walk, so what it has so far does not count.
    if (![key isEqualToString:walk.picked]) query.soFar = soFar;
    provider.ask(query, ^(SGLyricsResult *fresh) {
        BOOL failed = SGLyricsFailures(key) != failures, refused = SGLyricsRefusals(key) != refusals;
        if (fresh.karaokeLines.count && !fresh.provider) fresh.provider = provider.name;
        SGLyricsPrepareWords(query.trackID, fresh, ^{ take(fresh, failed, refused); });
    });
    query.soFar = nil;
    if (ask.answered) return;
    after(kHeadStart, ^{
        if (walk.over || ask.answered) return;
        SGLog(@"lyrics: %@ still out for %@ after %.0fs, not waited for", key, query.trackID, kHeadStart);
        ask.late = YES;
        proceed(walk);
    });
}

// Asks the one `key` is joined with now rather than at its own turn, which the walk may not come to. Not before it can say
// anything: a source that needs a name is left to its turn without one, and so is NetEase without the song's length. YES when it
// has answered already.
static BOOL askBeside(SGLyricsWalk *walk, NSString *key) {
    NSString *partner = walk.joins ? partnerOf(key) : nil;
    if (!partner || askOf(walk, partner)) return NO;
    BOOL ahead = [walk.order indexOfObject:partner inRange:NSMakeRange(walk.index, walk.order.count - walk.index)] != NSNotFound;
    SGLyricsProvider *provider = SGLyricsProviderFor(partner);
    if ((!ahead && ![walk.passedOver containsObject:partner]) || holdsBefore(walk, partner)) return NO;
    if ((provider.needsName && !named(walk.query)) || ([partner isEqualToString:kTimesKey] && walk.query.seconds <= 0)) return NO;
    SGLyricsWalkAsk *beside = walk.beside = [SGLyricsWalkAsk new];
    beside.provider = provider;
    sendAsk(walk, beside);
    return beside.answered;
}

static void askSource(SGLyricsWalk *walk, SGLyricsProvider *provider) {
    SGLyricsWalkAsk *next = [SGLyricsWalkAsk new];
    next.provider = provider;
    [walk.asks addObject:next];
    askBeside(walk, provider.key);
    sendAsk(walk, next);
}

// Asks the next source in the order that can be asked. NO when there is none left.
static BOOL askNext(SGLyricsWalk *walk) {
    SGLyricsQuery *query = walk.query;
    SGLyricsResult *merged = walk.merged;
    while (YES) {
        if (walk.index >= walk.order.count) {
            // A source that matches by id named the track partway down: the ones passed over ask now,
            // in the order they came in. Once, since they cannot be passed over again with a name.
            if (!walk.passedOver.count || !named(query)) return NO;
            SGLog(@"lyrics: %@ named partway as \"%@\", asking %@ after all", query.trackID,
                  SGLyricsLogName(query), [walk.passedOver componentsJoinedByString:@", "]);
            walk.order = walk.passedOver;
            walk.index = 0;
            walk.passedOver = [NSMutableArray array];
        }
        if (holdsBefore(walk, walk.order[walk.index])) {
            if (!walk.held) SGLog(@"lyrics: %@ is up next, %@ is asked once it plays", query.trackID, walk.order[walk.index]);
            walk.held = YES;
            sg_standing[query.trackID] = walk;
            return YES;
        }
        SGLyricsProvider *provider = SGLyricsProviderFor(walk.order[walk.index++]);
        // Not yet known asks: wrongly passing Genius over would keep "no lyrics" for a track Spotify has none for.
        // The source picked for the track is asked whatever Spotify has: the pick stands timed or not.
        if (provider.untimed && ![provider.key isEqualToString:walk.picked]
            && (merged.karaokeLines.count || merged.texts.count || SGLyricsSpotifyHas(query.trackID) == 1)) {
            walk.leftToSpotify = YES;
            continue;
        }
        // The user's own file for the track is found by the track's id, so a link needs no name.
        BOOL ownFile = [provider.key isEqualToString:SGImportedLRCKey] && SGImportedLyricsLinkFor(query.trackID);
        if (provider.needsName && !named(query) && !ownFile) {
            [walk.passedOver addObject:provider.key];
            continue;
        }
        if (SGKaraokeLinesTiming(merged.karaokeLines) == SGKaraokeTimingLine && SGFlag(SGKeyLyricsPreferWordTiming, NO)) {
            SGLog(@"lyrics: %@ line timed by %@, asking on for words timed", query.trackID, merged.provider);
        }
        if (walk.beside && [provider.key isEqualToString:walk.beside.provider.key]) {
            [walk.asks addObject:walk.beside];
            walk.beside = nil;
            proceed(walk);
            return YES;
        }
        askSource(walk, provider);
        return YES;
    }
}

// The first timed lines go to the mod's own views while the walk looks on, once: what it ends with takes their place. Only lines
// that can be judged, against Spotify's words or with none of Spotify's to judge them by; until its reply is in they wait.
// Spotify's own timed lines are LyricsHook.x's to hand on. Not for the track up next, which nothing shows, nor before the names a
// track plays under have settled, which can be another recording's than it was asked for under, nor with a source picked for
// the track, whose lines are the ones to show.
static NSString *sg_settling;   // the track whose names have not stood for kNamesSettle yet
static void offerEarly(SGLyricsWalk *walk) {
    NSString *trackID = walk.query.trackID;
    SGLyricsResult *merged = walk.merged;
    if (walk.over || walk.offered || !timed(merged) || [sg_ahead containsObject:trackID]
        || [trackID isEqualToString:sg_settling] || SGLyricsChosenSource(trackID)) return;
    SGLyricsWordSets *spotify = sg_spotifyWords[trackID];
    if (spotify ? spotify.starts != nil : SGLyricsSpotifyHas(trackID) != 0) return;
    walk.offered = YES;
    if (SGKaraokeLinesTiming(SGKaraokeLinesForTrack(trackID)) != SGKaraokeTimingNone) return;
    NSArray<SGKaraokeLine *> *offered = merged.karaokeLines;
    NSString *provider = merged.provider;
    SGLog(@"lyrics: %@ shows %@'s %@ lines while the search goes on", trackID, provider, timingName(offered));
    SGLyricsSetCredit(trackID, provider);
    SGKaraokeKeepLines(trackID, offered);
    [sg_waiting[trackID] addObject:^(SGLyricsResult *lyrics) {
        if (!lyrics.karaokeLines.count || lyrics.karaokeLines == offered) return;
        // Lines of someone else's since, Spotify's above all, stand when they are timed finer.
        if (!lyrics.picked && ![SGLyricsCreditFor(trackID) isEqualToString:provider]
            && SGKaraokeLinesTiming(SGKaraokeLinesForTrack(trackID)) < SGKaraokeLinesTiming(lyrics.karaokeLines)) return;
        SGLyricsSetCredit(trackID, lyrics.provider);
        SGKaraokeKeepLines(trackID, lyrics.karaokeLines);
    }];
}

// What the walk does next. At its start, when a source answers, and when a wait is over.
static void proceed(SGLyricsWalk *walk) {
    if (walk.joined && !walk.joined.answered) return;   // milliseconds, and it comes back here
    merge(walk);
    if (!walk.ended) {
        SGLyricsWalkAsk *last = walk.asks.lastObject;
        if (last && !last.answered && !last.late) {
            offerEarly(walk);
            return;
        }
        if (askNext(walk)) {
            offerEarly(walk);
            return;
        }
    }
    // Nothing more to ask. What is still out may yet have better, for a while; with no lyrics at all to hand out it has
    // until the walk's limit.
    BOOL something = walk.ended || walk.merged.karaokeLines.count || walk.merged.texts.count;
    if (!(walk.open || walk.partnerOut) || (something && walk.waited)) {
        finish(walk);
        return;
    }
    offerEarly(walk);
    if (!something || walk.waiting) return;
    walk.waiting = YES;
    after(kHigherWait, ^{
        if (walk.over) return;
        walk.waiting = NO;
        // A pick is what the user asked for, so the order's answer waits again while it is out.
        walk.waited = !pickIsOut(walk);
        proceed(walk);
    });
}

// What saved lyrics were made under: the order without the user's own files, which are asked before saved
// lyrics are used and never saved, the timing asked for, and whether Spicy Lyrics has its key: without one it
// answers nothing, and lyrics saved then would hide it once the key is in; and whether two sources are joined. A file made
// under another is not read. OfflineLyrics.x has the same (sourcesSignature).
static NSString *cacheOrder(void) {
    NSMutableArray<NSString *> *order = [SGLyricsOrder() mutableCopy];
    [order removeObject:SGImportedLRCKey];
    return [NSString stringWithFormat:@"%@%@%@%@", [order componentsJoinedByString:@","],
            SGFlag(SGKeyLyricsPreferWordTiming, NO) ? @"+words" : @"", SGLyricsJoinsPair() ? @"+pair" : @"", SGSpicyLyricsKeySet() ? @"+spicy" : @""];
}

static NSString *savedUnder(SGLyricsQuery *query) {
    // Lyrics saved for a video before its length was looked at can have the song's times (Musixmatch.m).
    return query.video ? [cacheOrder() stringByAppendingString:@"+video"] : cacheOrder();
}

// Saved before the credits were left out (LyricsCredits.m), by the sources that send them. The file loses them too: words filled
// in later are saved only in one that holds the very lines.
static SGLyricsResult *savedClean(SGLyricsResult *saved, SGLyricsQuery *query) {
    if (!saved.karaokeLines.count || ![@[@"KuGou", @"QQ Music", @"NetEase"] containsObject:saved.provider ?: @""]) return saved;
    NSArray<SGKaraokeLine *> *lines = saved.givenLines ?: saved.karaokeLines;
    NSRange kept;
    SGLyricsResult *clean = SGLyricsWithoutCredits(saved, query.title, query.artist, &kept);
    if (clean && kept.length != lines.count) SGLyricsCacheCutLines(query.trackID, lines, kept, clean);
    mendSpaces(query.trackID, clean);
    return clean;
}

static void runWalk(SGLyricsWalk *walk, SGLyricsResult *old, NSString *source, SGLyricsResult *saved, BOOL savedExpired, BOOL missing);

// `again`: how many walks the track had before this one for being renamed, and `old` the lyrics it had under its other
// name, which stand as saved ones past their time do.
static void startWalk(NSString *trackID, SGLyricsQuery *query, NSUInteger again, SGLyricsResult *old) {
    [sg_standing removeObjectForKey:trackID];   // one asked for under other names or settings
    SGLyricsWalk *walk = [SGLyricsWalk new];
    walk.query = query;
    SGLog(@"lyrics: %@ is_explicit %@", trackID, query.mark ?: @"not known");
    walk.asks = [NSMutableArray array];
    walk.passedOver = [NSMutableArray array];
    walk.answers = [NSMutableDictionary dictionary];
    SGLyricsAsked *asked = walk.asked = [SGLyricsAsked new];
    asked.title = query.title;
    asked.artist = query.artist;
    asked.seconds = query.seconds;
    asked.again = again;
    asked.walk = walk;
    sg_askedAs[trackID] = asked;
    SGLyricsCacheReadPick(trackID, ^(NSString *source, SGLyricsResult *saved, BOOL expired, BOOL missing) {
        if (!walk.over) runWalk(walk, old, source, savedClean(saved, query), expired, missing);
    });
    if (old || SGLyricsChosenSource(trackID)) return;
    // Asked for now and not once the pick is read: at launch each turn of a busy main queue took up to a second.
    walk.readAs = savedUnder(query);
    SGLyricsCacheRead(trackID, walk.readAs, ^(SGLyricsResult *saved, BOOL expired) {
        walk.saved = saved;
        walk.savedExpired = expired;
        walk.savedIn = YES;
        dispatch_block_t read = walk.read;
        walk.read = nil;
        if (read) read();
    });
}

// The most the walk may take from now. Standing still for a track that has not begun does not count.
static void limit(SGLyricsWalk *walk) {
    NSUInteger number = ++walk.limits;
    after(kWalkLimit, ^{
        if (walk.over || walk.held || walk.limits != number) return;
        SGLog(@"lyrics: %@ took %.0fs, ends with what there is", walk.query.trackID, kWalkLimit);
        // A walk with nothing out has ended before this. The source out may be one asked since the last merge.
        walk.open = YES;
        finish(walk);
    });
}

// `source` is the pick on disk and `saved` its lyrics; `missing` when it was asked and had nothing lately.
static void runWalk(SGLyricsWalk *walk, SGLyricsResult *old, NSString *source, SGLyricsResult *saved, BOOL savedExpired, BOOL missing) {
    SGLyricsQuery *query = walk.query;
    SGLyricsAsked *asked = walk.asked;
    NSString *trackID = query.trackID;
    NSUInteger again = asked.again;
    NSMutableArray<NSString *> *order = [SGLyricsOrder() mutableCopy];
    NSString *chosen = SGLyricsChosenSource(trackID);
    // Under a new name the source may have the song after all.
    if (!chosen && source && (!missing || again) && [order containsObject:source]) {
        SGLyricsTakeChoice(trackID, source);
        chosen = source;
    }
    if (chosen && [order containsObject:chosen]) {
        [order removeObject:chosen];
        [order insertObject:chosen atIndex:0];
    } else if (chosen) {
        SGLyricsDropChoice(trackID, chosen);
        chosen = nil;
    }
    // The user's own file for the track is asked next, wherever the order has it: it wins over every source.
    if (![chosen isEqualToString:SGImportedLRCKey] && [order containsObject:SGImportedLRCKey] && SGImportedLyricsLinkFor(trackID)) {
        [order removeObject:SGImportedLRCKey];
        [order insertObject:SGImportedLRCKey atIndex:chosen ? 1 : 0];
    }
    walk.order = order;
    walk.picked = chosen;
    walk.joins = SGLyricsJoinsPair() && !partnerOf(chosen);
    void (^ask)(void) = ^{
        walk.saved = nil;
        SGLog(@"lyrics: asking %@ for %@ as \"%@\", album \"%@\", %lds",
              [order componentsJoinedByString:@", "], trackID, SGLyricsLogName(query), SGLogName(trackID, query.album), (long)query.seconds);
        limit(walk);
        if (walk.picked) after(kPickWait, ^{
            if (walk.over) return;
            walk.pickWaited = YES;
            if (walk.waiting) walk.waited = YES;   // an answer is in and waits for nothing but the pick
            proceed(walk);
        });
        proceed(walk);
    };
    void (^use)(SGLyricsResult *) = ^(SGLyricsResult *lyrics) {
        BOOL none = !lyrics.karaokeLines.count && !lyrics.texts.count;
        SGLog(@"lyrics: %@ %@", trackID, none ? @"is saved as having no lyrics, no source asked"
              : lyrics.picked ? @"read from the pick's saved lyrics" : @"read from the saved lyrics");
        noteCredit(lyrics);
        walk.merged = lyrics;
        walk.pickedAnswered = lyrics.picked;
        walk.saveAs = nil;
        asked.title = lyrics.title;
        asked.artist = lyrics.artist;
        asked.seconds = lyrics.seconds;
        finish(walk);
    };
    // The pick's own lyrics stand over the order's, and its answer is the pick's, not one to save as the order's.
    if (chosen) {
        if (![chosen isEqualToString:source]) saved = nil;
        BOOL renamed = saved && otherNames(saved.title, saved.artist, saved.seconds, query);
        if (saved && !savedExpired && !(again && renamed)) {
            use(saved);
            return;
        }
        walk.pickRenamed = renamed && !again;   // asked again under the names it plays under, its answer counts
        walk.expired = saved ?: old;
        ask();
        return;
    }
    walk.saveAs = savedUnder(query);
    if (old) {
        walk.expired = old;
        ask();
        return;
    }
    void (^read)(SGLyricsResult *, BOOL) = ^(SGLyricsResult *saved, BOOL expired) {
        if (walk.over) return;   // the track was renamed meanwhile
        if (SGLyricsIsAnotherSong(trackID, saved)) {
            // The file stays until the walk's answer takes its place.
            SGLog(@"lyrics: the saved lyrics of %@ are another song's, asking again", trackID);
            saved = nil;
        }
        // Without lines it is the answer that no source has the song, which never stands over what the sources say now.
        BOOL none = saved && !saved.karaokeLines.count && !saved.texts.count;
        if (again && saved && otherNames(saved.title, saved.artist, saved.seconds, query)) expired = YES;
        if (expired && !none) walk.expired = saved;
        if (!saved || expired) {
            ask();
            return;
        }
        // The user's own file stands over saved lyrics, and may have been imported since they were saved.
        if (![order containsObject:SGImportedLRCKey]) {
            use(saved);
            return;
        }
        SGLyricsProviderFor(SGImportedLRCKey).ask(query, ^(SGLyricsResult *own) {
            if (walk.over) return;
            if (own.karaokeLines.count || own.texts.count) ask();
            else use(saved);
        });
    };
    void (^prepared)(SGLyricsResult *, BOOL) = ^(SGLyricsResult *saved, BOOL expired) {
        SGLyricsResult *clean = savedClean(saved, query);
        SGLyricsPrepareWords(trackID, clean, ^{ read(clean, expired); });
    };
    if (![walk.readAs isEqualToString:walk.saveAs]) {
        SGLyricsCacheRead(trackID, walk.saveAs, prepared);
        return;
    }
    dispatch_block_t now = ^{ prepared(walk.saved, walk.savedExpired); };
    if (walk.savedIn) now();
    else walk.read = now;
}

// Starts the walk as soon as the player has named the track, or once it has waited long enough
// that it is not going to: a track opened for something other than what is playing is never named.
static void whenNamed(NSString *trackID, NSTimeInterval waited) {
    SGLyricsQuery *query = SGLyricsQueryFor(trackID);
    if (named(query) || waited >= kNameWait) {
        if (!named(query)) SGLog(@"lyrics: the player never named %@ in %.1fs", trackID, waited);
        startWalk(trackID, query, 0, nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kNamePoll * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        whenNamed(trackID, waited + kNamePoll);
    });
}

BOOL SGLyricsFetching(NSString *trackID) {
    return trackID && sg_waiting[trackID] != nil;
}

// Main queue. The track asked for ahead plays, or someone else wants its lyrics: what was put off for it is done now.
static void noLongerAhead(NSString *trackID) {
    if (![sg_ahead containsObject:trackID]) return;
    [sg_ahead removeObject:trackID];
    SGLyricsWalk *walk = sg_askedAs[trackID].walk;
    if (sg_waiting[trackID]) {
        BOOL held = walk.held;
        if (held) {
            walk.held = NO;
            [sg_standing removeObjectForKey:trackID];
            limit(walk);
        }
        // Not one still reading what is saved, which has asked nothing and stands before nothing.
        if ((held || walk.asks.count) && !walk.over) proceed(walk);
        return;
    }
    [sg_standing removeObjectForKey:trackID];
    SGLyricsResult *kept = [sg_kept[trackID] isKindOfClass:SGLyricsResult.class] ? sg_kept[trackID] : nil;
    SGLyricsFillWords(trackID, kept, SGLyricsQueryFor(trackID), walk.answers);
}

void SGLyricsPrefetchNext(NSString *trackID) {
    setUp();
    // One that stood still for another track, which did not come to play.
    for (NSString *track in sg_standing.allKeys) {
        if ([track isEqualToString:trackID]) continue;
        BOOL found = sg_standing[track].over;   // its starred words are still to be filled when it plays
        sg_standing[track].over = YES;
        [sg_standing removeObjectForKey:track];
        if (found) continue;
        [sg_ahead removeObject:track];
        [sg_waiting removeObjectForKey:track];   // whoever else asks ends the standing still
    }
    if (!trackID.length || sg_kept[trackID] || sg_waiting[trackID]) return;
    [sg_ahead addObject:trackID];
    sg_waiting[trackID] = [NSMutableArray array];
    [sg_askedAs removeObjectForKey:trackID];
    whenNamed(trackID, 0);
}

void SGLyricsFetch(NSString *trackID, void (^done)(SGLyricsResult *result)) {
    setUp();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!trackID.length) {
            done(nil);
            return;
        }
        noLongerAhead(trackID);
        id kept = sg_kept[trackID];
        if (kept) {
            done(kept == NSNull.null ? nil : kept);
            return;
        }
        NSMutableArray *waiting = sg_waiting[trackID];
        if (waiting) {
            [waiting addObject:[done copy]];
            return;
        }
        sg_waiting[trackID] = [NSMutableArray arrayWithObject:[done copy]];
        [sg_askedAs removeObjectForKey:trackID];   // an earlier walk's
        whenNamed(trackID, 0);
    });
}

NSNotificationName const SGLyricsRenamedNotification = @"spotifyglass.lyricsRenamed";

// Main queue. Asks again for the track playing when its walk asked under other names than these, its own.
static void askUnderOwnNames(NSString *trackID, SGLyricsQuery *query) {
    SGLyricsAsked *asked = sg_askedAs[trackID];
    id kept = sg_kept[trackID];
    NSMutableArray *waiting = sg_waiting[trackID];
    if (!asked || asked.again >= kAskedAgainMost || !(kept || waiting)
        || !otherNames(asked.title, asked.artist, asked.seconds, query)) return;
    SGLog(@"lyrics: %@ plays as \"%@\", %lds, and was asked for as \"%@\", %lds; asking again", trackID,
          SGLogName(trackID, query.title), (long)query.seconds, SGLogName(trackID, asked.title), (long)asked.seconds);
    asked.walk.over = YES;
    if (!waiting) {
        // The answer under the other names may show already. Who waits for a walk still running gets the new one's.
        waiting = sg_waiting[trackID] = [NSMutableArray arrayWithObject:^(SGLyricsResult *lyrics) {
            NSArray<SGKaraokeLine *> *shown = SGKaraokeLinesForTrack(trackID);
            if (lyrics == kept || !lyrics.karaokeLines.count) return;
            // Spotify's own lines stand when they are timed finer. The other version's go however they are timed.
            NSString *old = [kept isKindOfClass:SGLyricsResult.class] ? [(SGLyricsResult *)kept provider] : nil;
            if (!lyrics.picked && shown.count && ![SGLyricsCreditFor(trackID) isEqualToString:old]
                && SGKaraokeLinesTiming(shown) < SGKaraokeLinesTiming(lyrics.karaokeLines)) return;
            SGLyricsShow(trackID, lyrics.provider, lyrics.karaokeLines);
        }];
    }
    [sg_kept removeObjectForKey:trackID];
    removeMissing(trackID);
    startWalk(trackID, query, asked.again + 1, [kept isKindOfClass:SGLyricsResult.class] ? kept : nil);
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsRenamedNotification object:trackID];
}

// Main queue only. Who waits for sg_settling's names to settle.
static NSMutableArray<dispatch_block_t> *sg_settlingWaiting;

static void settledNames(void) {
    NSArray<dispatch_block_t> *waiting = sg_settlingWaiting;
    sg_settling = nil;
    sg_settlingWaiting = nil;
    for (dispatch_block_t each in waiting) each();
}

void SGLyricsFetchForPage(NSString *trackID, void (^done)(SGLyricsResult *result)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!trackID || ![trackID isEqualToString:sg_settling]) {
            SGLyricsFetch(trackID, done);
            return;
        }
        if (!sg_settlingWaiting) sg_settlingWaiting = [NSMutableArray array];
        [sg_settlingWaiting addObject:^{ SGLyricsFetch(trackID, done); }];
    });
}

void SGLyricsPlaying(NSString *trackID, SPTPlayerTrack *track) {
    if (!trackID.length) return;
    SGLyricsQuery *query = queryFrom(trackID, track);
    dispatch_async(dispatch_get_main_queue(), ^{
        static NSUInteger newest;
        NSUInteger report = ++newest;
        if (![trackID isEqualToString:sg_settling]) settledNames();   // another track's: it plays no more
        sg_settling = trackID;
        after(kNamesSettle, ^{
            if (report != newest) return;
            askUnderOwnNames(trackID, query);
            settledNames();
            SGLyricsWalk *walk = sg_askedAs[trackID].walk;
            if (sg_waiting[trackID] && walk) offerEarly(walk);
        });
    });
    SGLyricsPrefetch(trackID);   // after the names are known to be settling
}

void SGLyricsDropNone(void) {
    setUp();
    for (NSString *track in sg_kept.allKeys) if (sg_kept[track] == NSNull.null) [sg_kept removeObjectForKey:track];
    @synchronized (sg_missing) {
        [sg_missing removeAllObjects];
        atomic_fetch_add_explicit(&sg_missingEpoch, 1, memory_order_release);
    }
}

uint64_t SGLyricsMissingEpoch(void) {
    return atomic_load_explicit(&sg_missingEpoch, memory_order_acquire);
}

BOOL SGLyricsMayHave(NSString *trackID) {
    setUp();
    @synchronized (sg_missing) { return ![sg_missing containsObject:trackID]; }
}

void SGLyricsPrefetch(NSString *trackID) {
    if (!trackID.length) return;
    SGLyricsFetch(trackID, ^(SGLyricsResult *result) {});
}

NSInteger SGLyricsSpotifyHas(NSString *trackID) {
    setUp();
    if (!trackID) return -1;
    @synchronized (sg_spotifyHas) {
        NSNumber *has = sg_spotifyHas[trackID];
        return has ? has.integerValue : -1;
    }
}

static _Atomic unsigned sg_notesEpoch;
unsigned SGLyricsNotesEpoch(void) { return atomic_load_explicit(&sg_notesEpoch, memory_order_relaxed); }
void SGLyricsNotesEmptied(void) { atomic_fetch_add_explicit(&sg_notesEpoch, 1, memory_order_relaxed); }

void SGLyricsNoteSpotifyHas(NSString *trackID, BOOL has) {
    setUp();
    if (!trackID.length) return;
    @synchronized (sg_spotifyHas) {
        NSNumber *noted = sg_spotifyHas[trackID];
        if (noted && noted.boolValue == has) return;
        if (sg_spotifyHas.count >= kNotedTracks) {
            emptyKeepingPlaying(sg_spotifyHas);
            SGLyricsNotesEmptied();
        }
        sg_spotifyHas[trackID] = @(has);
    }
}

NSString *const SGLyricsOwnRequestKey = @"spotifyglass.ownRequest";

// The cards under the player load together, and the list is shown without any card still loading
// once this many milliseconds have passed (NowPlaying_ScrollImpl's scrollCardsAsyncLoadingTimeoutMs,
// 2 s unless the server says otherwise, 1 s at the least). The lyrics card is one of them and waits
// for the color-lyrics reply, which with a source of the mod's on comes after the chain has answered;
// so the wait is set to the most the flag allows.
id SGLyricsForcedFlag(NSString *key) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ on = SGLyricsEnabled(); });
    if (!on) return nil;
    if ([key isEqualToString:@"ios-nowplaying-scroll-impl.scroll_cards_async_loading_timeout_ms"]) return @5000;
    return nil;
}

// After an override; no row shows the timeout, so nothing is locked.
__attribute__((constructor)) static void registerForcer(void) {
    SGRegisterFlagForcer(NO, ^id(NSString *key) { return SGLyricsForcedFlag(key); }, nil);
}

#pragma mark - the language of translations

// Built once: SGLyricsTranslationLanguage reads it for every lyric line the lock screen shows.
NSArray<NSString *> *SGLyricsTranslationLanguages(void) {
    static NSArray<NSString *> *tags;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tags = @[@"", @"ar", @"zh-Hans", @"zh-Hant", @"cs", @"da", @"nl", @"en", @"fi", @"fr", @"de", @"el", @"he",
                 @"hi", @"hu", @"id", @"it", @"ja", @"ko", @"nb", @"pl", @"pt", @"ro", @"ru", @"sk", @"es", @"sv",
                 @"th", @"tr", @"uk", @"vi"];
    });
    return tags;
}

NSArray<NSString *> *SGLyricsTranslationLanguageNames(void) {
    NSLocale *english = [NSLocale localeWithLocaleIdentifier:@"en"];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *tag in SGLyricsTranslationLanguages()) {
        [names addObject:tag.length ? [english localizedStringForLocaleIdentifier:tag] ?: tag : @"Any · iPhone's language"];
    }
    return names;
}

NSString *SGLyricsTranslationLanguage(void) {
    NSArray<NSString *> *tags = SGLyricsTranslationLanguages();
    NSInteger index = SGInt(SGKeyLyricsTranslationLanguage, 0);
    return index > 0 && index < (NSInteger)tags.count ? tags[(NSUInteger)index] : nil;
}

NSString *SGLyricsCreditFor(NSString *trackID) {
    setUp();
    return trackID ? [sg_credits objectForKey:SGKaraokeLinesTrack(trackID)] : nil;
}

void SGLyricsSetCredit(NSString *trackID, NSString *name) {
    setUp();
    if (!trackID.length) return;
    [sg_credits setObject:name ?: @"Spotify" forKey:trackID];
}

// Once, at launch: the keys Musixmatch owned alone become an order, so the Lyrics page opens on what
// the install was already doing rather than on nothing.
void SGLyricsMigrateLegacyKeys(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults objectForKey:SGKeyLyricsProviders]) return;
    NSArray<NSString *> *order = fromLegacyKeys();
    if (!order.count) return;
    SGLyricsSetOrder(order);
    SGSetEnabled(SGKeyLyricsAllTracks, SGFlag(kLegacyAllTracks, NO));
    SGLog(@"lyrics: carried the Musixmatch switches over as %@", [order componentsJoinedByString:@", "]);
}

UIViewController *SGLyricsSourcesPage(void) {
    NSMutableArray<SGSource *> *all = [NSMutableArray array];
    for (SGLyricsProvider *provider in SGLyricsAllProviders()) {
        // The page is made on every open, so a key refused since the last one says so here.
        NSString *detail = [provider.key isEqualToString:SGSpicyLyricsKey] ? SGSpicyLyricsStatus() ?: provider.detail : provider.detail;
        if ([provider.key isEqualToString:@"musixmatch"] && SGMusixmatchQuiet()) detail = @"Not answering right now";
        [all addObject:[SGSource sourceWithKey:provider.key name:provider.name detail:detail]];
    }
    NSString *note = SGFlag(SGKeyLyricsPreferWordTiming, NO)
        ? @"Asked top to bottom until one has word timing. Sources get only the track, never your account."
        : @"Asked top to bottom until one has timed lyrics. Sources get only the track, never your account.";
    return SGSourcesPageMake(@"Lyrics sources", note,
                             all, ^NSArray<NSString *> * { return SGLyricsOrder(); }, ^(NSArray<NSString *> *keys) { SGLyricsSetOrder(keys); });
}

// Spotify's words can come after a source's are shown, from the saved lyrics above all. When those turn out to be another
// song's, Spotify's own go up at once, and the sources are asked again, each answer held against Spotify's words.
static void lookAtKept(NSString *trackID, NSArray<SGKaraokeLine *> *lines) {
    SGLyricsResult *kept = [sg_kept[trackID] isKindOfClass:SGLyricsResult.class] ? sg_kept[trackID] : nil;
    if (!kept) {
        SGLyricsWalk *walk = sg_waiting[trackID] ? sg_askedAs[trackID].walk : nil;
        if (walk.asks.count && !walk.over) proceed(walk);
        return;
    }
    if (kept.picked) return;
    if (!SGLyricsIsAnotherSong(trackID, kept)) {
        if (SGLyricsTakeClean(trackID, kept)) SGLyricsFillWords(trackID, kept, SGLyricsQueryFor(trackID), nil);
        return;
    }
    SGLog(@"lyrics: %@ shows %@ words from %@, asking again", trackID, kept.explicitVersion ? @"the explicit version's" : @"another song's", kept.provider);
    [sg_kept removeObjectForKey:trackID];
    if (lines.count && [SGLyricsCreditFor(trackID) isEqualToString:kept.provider]) SGLyricsShow(trackID, @"Spotify", lines);
    SGLyricsFetch(trackID, ^(SGLyricsResult *next) {
        if (!next.karaokeLines.count) return;
        if (!next.picked && lines.count && SGKaraokeLinesTiming(next.karaokeLines) > SGKaraokeLinesTiming(lines)) return;
        SGLyricsShow(trackID, next.provider, next.karaokeLines);
    });
}

// Lays what is kept for the track, and the answers of a walk under way, against Spotify's words before looking at them.
static void layAndLook(NSString *trackID, NSArray<SGKaraokeLine *> *lines, void (^then)(void)) {
    SGLyricsWordSets *spotify = sg_spotifyWords[trackID];
    NSMutableArray<SGLyricsResult *> *answers = [NSMutableArray array];
    SGLyricsResult *kept = [sg_kept[trackID] isKindOfClass:SGLyricsResult.class] ? sg_kept[trackID] : nil;
    if (kept.picked) mendSpaces(trackID, kept);
    else if (kept) [answers addObject:kept];
    SGLyricsWalk *walk = sg_waiting[trackID] ? sg_askedAs[trackID].walk : nil;
    for (SGLyricsWalkAsk *ask in walk.asks) if (ask.result) [answers addObject:ask.result];
    // The saved ones past their time, which the walk can fall back on.
    if (walk.expired && !walk.expired.picked) [answers addObject:walk.expired];
    if (walk.beside.result) [answers addObject:walk.beside.result];
    if (walk.joined.result) [answers addObject:walk.joined.result];
    dispatch_group_t laying = dispatch_group_create();
    BOOL any = NO;
    for (SGLyricsResult *each in answers) {
        if (!spotify || !each.wordSets || each.own || each.linked || each.cleanedBy == spotify) continue;
        any = YES;
        dispatch_group_enter(laying);
        SGLyricsPrepareWords(trackID, each, ^{ dispatch_group_leave(laying); });
    }
    // One with nothing to swap is laid at once, and the page waits for no turn of the main queue.
    if (any && dispatch_group_wait(laying, DISPATCH_TIME_NOW)) {
        // The walk can have ended meanwhile, with an answer that was not laid yet.
        dispatch_group_notify(laying, dispatch_get_main_queue(), ^{ layAndLook(trackID, lines, then); });
        return;
    }
    lookAtKept(trackID, lines);
    then();
}

void SGLyricsNoteSpotifyLines(NSString *trackID, NSArray<SGKaraokeLine *> *lines, void (^then)(void)) {
    setUp();
    SGLyricsResult *spotify = [SGLyricsResult new];
    // Asked for twice (the page, the card), the lines are read once.
    if (!sg_spotifyWords[trackID ?: @""]) spotify.karaokeLines = lines;
    SGLyricsPrepareWords(nil, spotify, ^{
        if (SGKaraokeLinesTiming(lines) != SGKaraokeTimingNone) spotify.wordSets.starts = [lines valueForKey:@"start"];
        if (spotify.wordSets && trackID.length) sg_spotifyWords[trackID] = spotify.wordSets;
        if (trackID.length) layAndLook(trackID, lines, then ?: ^{});
        else if (then) then();
    });
}

#pragma mark - a source picked for a track (LyricsPick.m)

// The picked answer stands in for the walk's, so a later request for the track, Spotify's own page's included,
// gets the same lines.
void SGLyricsKeepChosen(NSString *trackID, SGLyricsResult *result) {
    setUp();
    addPageLines(result);
    noteCredit(result);
    result.picked = YES;
    if (sg_kept.count >= kKeptTracks) emptyKeepingPlaying(sg_kept);
    sg_kept[trackID] = result;
    removeMissing(trackID);
}

id SGLyricsKeptAnswer(NSString *trackID) {
    setUp();
    return sg_kept[trackID];
}

void SGLyricsEachKept(void (^each)(NSString *trackID, SGLyricsResult *result)) {
    [sg_kept enumerateKeysAndObjectsUsingBlock:^(NSString *trackID, id kept, BOOL *stop) {
        if (kept != NSNull.null) each(trackID, kept);
    }];
}

void SGLyricsRestoreKept(NSString *trackID, id kept) {
    setUp();
    if (kept) sg_kept[trackID] = kept;
    else [sg_kept removeObjectForKey:trackID];
    if (kept == NSNull.null) addMissing(trackID);
    else removeMissing(trackID);
}

// The walk that is out gives no answer; its callers get a new one's.
static void startOver(NSString *track) {
    SGLyricsAsked *asked = sg_askedAs[track];
    if (!asked || !sg_waiting[track]) return;
    [sg_askedAs removeObjectForKey:track];
    asked.walk.over = YES;
    startWalk(track, SGLyricsQueryFor(track), asked.again, nil);
}

void SGLyricsStartOver(NSString *trackID) {
    setUp();
    startOver(trackID);
}

void SGLyricsDropKept(NSSet<NSString *> *picked) {
    setUp();
    for (NSString *track in sg_kept.allKeys) {
        if (sg_kept[track] != NSNull.null && ![picked containsObject:track]) [sg_kept removeObjectForKey:track];
    }
    for (NSString *track in sg_askedAs.allKeys) {
        SGLyricsAsked *asked = sg_askedAs[track];
        asked.walk.kept = nil;   // no late answer of a walk made under the old setting is taken
        if (sg_kept[track] && !sg_waiting[track]) continue;   // the names it was asked under still count, for a "no lyrics" that stays
        if (sg_waiting[track]) startOver(track);
        else [sg_askedAs removeObjectForKey:track];
    }
}
