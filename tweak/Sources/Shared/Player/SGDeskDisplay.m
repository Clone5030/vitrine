#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"

#import "PlayerState.h"
#import "SGDeskDisplay.h"
#import "SGLastTrack.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import <Security/Security.h>
#import <math.h>
#import <stdatomic.h>

static BOOL lyricsHasName(SGLyricsQuery *query) { return query.title.length && query.artist.length; }
static void deskLyricsStep(SGLyricsQuery *query, NSArray<NSString *> *order, NSUInteger i, NSString *pick,
                          SGLyricsResult *best, BOOL (^stillCurrent)(void), void (^done)(SGLyricsResult *)) {
    if (!stillCurrent()) { done(nil); return; }
    SGLyricsProvider *provider = nil;
    while (i < order.count) {
        provider = SGLyricsProviderFor(order[i++]);
        if (provider && !provider.untimed && (!provider.needsName || lyricsHasName(query))) break;
        provider = nil;
    }
    if (!provider) { done(best); return; }
    // These are Vitrine's installed, enabled providers. Any approved Spicy key remains on the iPhone.
    provider.ask(query, ^(SGLyricsResult *fresh) {
        if (!stillCurrent()) { done(nil); return; }
        if (!query.title.length && fresh.title.length) query.title = fresh.title;
        if (!query.artist.length && fresh.artist.length) query.artist = fresh.artist;
        if (!query.album.length && fresh.album.length) query.album = fresh.album;
        if (!query.seconds && fresh.seconds) query.seconds = fresh.seconds;
        if (fresh.instrumental) { done(nil); return; }
        BOOL timed = fresh.karaokeLines.count && SGKaraokeLinesTiming(fresh.karaokeLines) != SGKaraokeTimingNone;
        if (timed) {
            if (!fresh.provider) fresh.provider = provider.name;
            if ([provider.key isEqualToString:pick] || [provider.key isEqualToString:SGImportedLRCKey] ||
                !SGFlag(SGKeyLyricsPreferWordTiming, NO) || SGKaraokeLinesTiming(fresh.karaokeLines) == SGKaraokeTimingWords) {
                done(fresh);
                return;
            }
        }
        deskLyricsStep(query, order, i, pick, best ?: (timed ? fresh : nil), stillCurrent, done);
    });
}
static void deskLyricsFetch(NSString *trackID, BOOL (^stillCurrent)(void), void (^done)(SGLyricsResult *)) {
    if (!trackID.length || !stillCurrent()) { done(nil); return; }
    NSMutableArray<NSString *> *order = [SGLyricsOrder() mutableCopy];
    NSString *pick = SGLyricsChosenSource(trackID);
    if (pick && [order containsObject:pick]) { [order removeObject:pick]; [order insertObject:pick atIndex:0]; }
    SGLyricsQuery *query = SGLyricsQueryFor(trackID);
    if (!query) { done(nil); return; }
    deskLyricsStep(query, order, 0, pick, nil, stillCurrent, done);
}

static NSString *const kEnabled = @"spotifyglass.deskDisplay.enabled";
// Reuse the lyrics view’s persisted preference without importing its UI layer.
static _Atomic(SGDeskBackingCueReader) deskBackingCueReader;
void SGDeskDisplaySetBackingCueReader(SGDeskBackingCueReader reader) {
    atomic_store(&deskBackingCueReader, reader);
}
static NSString *const kExtraPlayback = @"spotifyglass.deskDisplay.extraPlayback";
static NSString *const kShowNext = @"spotifyglass.deskDisplay.shareNext";
static NSString *const kShowSheet = @"spotifyglass.deskDisplay.lyricSheet";
static NSString *const kShowLyric = @"spotifyglass.deskDisplay.lyric";
static NSString *const kHost = @"spotifyglass.deskDisplay.host";

static NSDictionary *keyQuery(void) {
    return @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService:@"Vitrine Desk Display",
             (__bridge id)kSecAttrAccount:@"publisher"};
}
static NSString *readKey(void) {
    NSMutableDictionary *query = [keyQuery() mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef data = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &data) != errSecSuccess || !data) return nil;
    return [[NSString alloc] initWithData:CFBridgingRelease(data) encoding:NSUTF8StringEncoding];
}
static BOOL saveKey(NSString *value) {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *fields = @{(__bridge id)kSecValueData:data};
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)keyQuery(), (__bridge CFDictionaryRef)fields);
    if (status != errSecItemNotFound) return status == errSecSuccess;
    NSMutableDictionary *item = [keyQuery() mutableCopy];
    [item addEntriesFromDictionary:fields];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)item, NULL) == errSecSuccess;
}
static BOOL validToken(NSString *value) {
    if (value.length < 24 || value.length > 160) return NO;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar ch = [value characterAtIndex:i];
        if (ch < 33 || ch > 126) return NO;
    }
    return YES;
}
static NSURL *endpoint(NSString *text) {
    NSURLComponents *c = [NSURLComponents componentsWithString:([text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"")];
    if (![c.scheme.lowercaseString isEqualToString:@"https"] || !c.host.length || c.user || c.password || c.port || c.query || c.fragment ||
        (c.path.length && ![c.path isEqualToString:@"/"])) return nil;
    c.path = @"";
    return c.URL;
}
static void alertInfo(NSString *title, NSString *detail) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [SGTopController() presentViewController:a animated:YES completion:nil];
}

static NSString *deskRandomKey(void) {
    return [[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString];
}
static NSString *deskTruncate(NSString *text, NSUInteger limit) {
    if (text.length <= limit) return text ?: @"";
    NSRange cluster = [text rangeOfComposedCharacterSequenceAtIndex:limit];
    return [text substringToIndex:cluster.location];
}
// Read only metadata Spotify already exposes. No IDs, playlist names, history or queue entries beyond one song.
static NSString *deskNextArt(NSDictionary *metadata) {
    for (NSString *key in @[@"image_url", @"image_large_url", @"image_xlarge_url"]) {
        id value = metadata[key];
        if (![value isKindOfClass:NSString.class] || ![value length] || [value length] > 220) continue;
        NSString *link = value;
        if ([link hasPrefix:@"spotify:image:"]) link = [@"https://i.scdn.co/image/" stringByAppendingString:[link substringFromIndex:14]];
        NSURLComponents *parts = [NSURLComponents componentsWithString:link];
        if ([parts.scheme isEqualToString:@"https"] && [parts.host isEqualToString:@"i.scdn.co"] && [parts.path hasPrefix:@"/image/"] &&
            !parts.query && !parts.fragment && !parts.port && !parts.user && !parts.password) return link;
    }
    return @"";
}
static NSDictionary *deskPlaybackDetails(SPTPlayerState *state) {
    BOOL more = SGFlag(kExtraPlayback, NO), next = SGFlag(kShowNext, NO);
    if (!more && !next) return @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    SPTPlayerOptions *options = state.options;
    BOOL repeatsTrack = [options respondsToSelector:@selector(repeatingTrack)] && options.repeatingTrack;
    if (more) {
        if ([options respondsToSelector:@selector(shufflingContext)]) out[@"shuffle"] = @(options.shufflingContext);
        if ([options respondsToSelector:@selector(repeatingTrack)] && [options respondsToSelector:@selector(repeatingContext)]) {
            out[@"repeatMode"] = repeatsTrack ? @"track" : options.repeatingContext ? @"context" : @"off";
        }
    }
    if (!next || repeatsTrack || ![state respondsToSelector:@selector(future)]) return out;
    NSArray *future = state.future;
    if (![future isKindOfClass:NSArray.class]) return out;
    if (more) out[@"queuePreviewCount"] = @(MIN(future.count, 999)); // available to Spotify's player, not the full queue length
    Class cls = NSClassFromString(@"SPTPlayerTrack");
    NSUInteger inspected = 0;
    for (id item in future) {
        if (++inspected > 15) break;
        if (![item isKindOfClass:cls]) continue;
        SPTPlayerTrack *candidate = item;
        NSString *uri = SGURIString(candidate.URI);
        if (![uri hasPrefix:@"spotify:track:"] && ![uri hasPrefix:@"spotify:local:"]) continue;
        NSString *title = candidate.trackTitle;
        if (![title isKindOfClass:NSString.class] || !title.length) continue;
        out[@"nextTitle"] = deskTruncate(title, 180);
        id performer = [candidate respondsToSelector:@selector(artistName)] ? candidate.artistName : nil;
        if ([performer isKindOfClass:NSString.class] && [performer length]) out[@"nextArtist"] = deskTruncate(performer, 160);
        if (more) {
            id data = [candidate respondsToSelector:@selector(metadata)] ? candidate.metadata : nil;
            if ([data isKindOfClass:NSDictionary.class]) {
                id album = data[@"album_title"];
                if ([album isKindOfClass:NSString.class] && [album length]) out[@"nextAlbum"] = deskTruncate(album, 180);
                NSString *art = deskNextArt(data);
                if (art.length) out[@"nextArt"] = art;
            }
        }
        break;
    }
    return out;
}
static NSArray *deskSheetRow(SGKaraokeLine *line, SGKaraokeLine *parent, BOOL includeWords, NSUInteger *budget) {
    if (!line) return nil;
    BOOL untimed = line.timing == SGKaraokeTimingNone || (parent && line.end <= line.start);
    if (untimed && !parent) return nil;
    NSInteger start = untimed ? parent.start : line.start;
    if (start < 0 || start > 86400000) return nil;
    NSMutableString *text = [NSMutableString string];
    NSMutableArray *words = [NSMutableArray array];
    for (SGKaraokeWord *word in line.words) {
        if (!word.text.length) continue;
        if (text.length && !word.joined) [text appendString:@" "];
        NSUInteger from = text.length;
        [text appendString:word.text];
        if (text.length > 360) return nil;
        if (includeWords && !untimed && line.timing == SGKaraokeTimingWords && *budget && words.count < 96 &&
            word.start >= 0 && word.end >= word.start && word.end <= 86400000) {
            [words addObject:@[@(from), @(text.length), @(word.start), @(word.end)]];
            *budget -= 1;
        }
    }
    if (!text.length) return nil;
    NSInteger end = MIN(86400000, MAX(start, untimed ? parent.end : line.end));
    return words.count ? @[@(start), @(end), text, words] : @[@(start), @(end), text];
}

static NSArray *deskSheetRows(NSArray<SGKaraokeLine *> *lines, BOOL includeWords) {
    NSMutableDictionary<NSString *, NSNumber *> *voices = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    NSUInteger budget = 2200, totalRows = 0;
    for (SGKaraokeLine *line in SGKaraokeInTimeOrder(lines)) {
        NSArray *base = deskSheetRow(line, nil, includeWords, &budget);
        if (!base) continue;
        ++totalRows;
        NSMutableDictionary *detail = [NSMutableDictionary dictionary];
        if (line.align == SGKaraokeAlignTrailing) detail[@"align"] = @1;
        if (line.voice.length && !voices[line.voice] && voices.count < 16) voices[line.voice] = @(voices.count);
        NSNumber *voice = line.voice.length ? voices[line.voice] : nil;
        if (voice) detail[@"voice"] = voice; // anonymous, stable within this sheet only
        if (totalRows < 220) {
            NSArray *backing = deskSheetRow(line.backing, line, includeWords, &budget);
            if (backing) { detail[@"backing"] = backing; ++totalRows; }
        }
        if (detail.count) {
            NSMutableArray *row = [base mutableCopy];
            if (row.count == 3) [row addObject:@[]];
            [row addObject:detail]; [rows addObject:row];
        } else [rows addObject:base];
        if (totalRows >= 220) break;
    }
    return rows;
}

@interface SGDeskPublisher : NSObject <SGPlayerStateObserver, NSURLSessionTaskDelegate>
@property(nonatomic, copy) NSString *status;
@property(nonatomic) BOOL dirty;
@property(nonatomic) NSTimeInterval lastSent, lastIdle, lastCheck, failuresUntil;
@property(nonatomic, copy) NSDictionary *lastFrame;
@property(nonatomic, copy) NSString *lyricTrack;
@property(nonatomic, copy) NSString *fetchedSource;
@property(nonatomic, copy) NSArray<SGKaraokeLine *> *fetchedLines;
@property(nonatomic, copy) NSArray<SGLyricsLink *> *fetchedLinks;
@property(nonatomic) BOOL lyricPending;
@property(nonatomic) NSURLSession *session;
@property(nonatomic) NSURLSessionDataTask *task, *sheetTask;
@property(nonatomic, copy) NSString *sheetTrack, *sheetKey, *sheetRevision;
@property(nonatomic, strong) NSArray<SGKaraokeLine *> *sheetLines;
@property(nonatomic) BOOL sheetBackingOnCue;
@property(nonatomic, strong) NSData *sheetJSON;
@property(nonatomic) NSTimeInterval nextSheetAttempt;
@property(nonatomic) NSTimer *timer;
- (void)toggle;
@end
static SGDeskPublisher *publisher;
@implementation SGDeskPublisher
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
- (void)start {
    if (self.session) return;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.URLCache = nil;
    config.timeoutIntervalForRequest = 4;
    config.timeoutIntervalForResource = 6;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
}
- (void)clearSheet {
    [self.sheetTask cancel];
    self.sheetTask = nil;
    self.sheetTrack = nil; self.sheetKey = nil; self.sheetRevision = nil;
    self.sheetLines = nil; self.sheetJSON = nil; self.nextSheetAttempt = 0;
}
- (void)prepareSheet:(NSArray<SGKaraokeLine *> *)lines forTrack:(NSString *)track source:(NSString *)source credits:(NSArray *)credits {
    if (![self.sheetTrack isEqualToString:track]) {
        [self clearSheet];
        self.sheetTrack = track;
        self.sheetKey = deskRandomKey();
    }
    SGDeskBackingCueReader cueReader = atomic_load(&deskBackingCueReader);
    BOOL cue = cueReader ? cueReader() : NO;
    if (self.sheetLines == lines && self.sheetBackingOnCue == cue) return;
    self.sheetLines = lines; self.sheetBackingOnCue = cue;
    [self.sheetTask cancel]; self.sheetTask = nil;
    self.sheetJSON = nil; self.sheetRevision = nil; self.nextSheetAttempt = 0;
    NSString *revision = deskRandomKey();
    for (NSNumber *useWords in @[@YES, @NO]) {
        NSArray *rows = deskSheetRows(lines, useWords.boolValue);
        if (!rows.count) return;
        NSDictionary *body = @{@"v":@1, @"type":@"lyrics-sheet", @"sheetKey":self.sheetKey, @"revision":revision,
                               @"rows":rows, @"backingOnCue":@(cue), @"source":deskTruncate(source, 160), @"credits":credits ?: @[]};
        NSData *encoded = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        if (encoded.length > 0 && encoded.length <= 120 * 1024) {
            self.sheetRevision = revision; self.sheetJSON = encoded; return;
        }
    }
}
- (void)submitSheetTo:(NSURL *)base token:(NSString *)token forFrame:(NSDictionary *)frame {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!SGFlag(kEnabled, NO) || !SGFlag(kShowLyric, NO) || !SGFlag(kShowSheet, NO) || self.sheetTask ||
        now < self.nextSheetAttempt || !self.sheetJSON || ![self.sheetKey isEqualToString:frame[@"sheetKey"]] ||
        ![self.sheetRevision isEqualToString:frame[@"sheetRevision"]]) return;
    self.nextSheetAttempt = now + 6;
    NSString *revision = self.sheetRevision;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[base URLByAppendingPathComponent:@"lyrics"]];
    r.HTTPMethod = @"POST";
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    r.HTTPBody = self.sheetJSON;
    __weak SGDeskPublisher *weak = self;
    self.sheetTask = [self.session dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SGDeskPublisher *p = weak;
            if (![p.sheetRevision isEqualToString:revision]) return;
            p.sheetTask = nil;
            NSInteger code = [(NSHTTPURLResponse *)response statusCode];
            if (code == 400 || code == 413) { p.sheetJSON = nil; p.sheetRevision = nil; }
            if (error || code == 429 || code >= 500) p.nextSheetAttempt = NSProcessInfo.processInfo.systemUptime + 16;
        });
    }];
    [self.sheetTask resume];
}
- (void)submit:(NSDictionary *)frame {
    NSURL *base = endpoint([NSUserDefaults.standardUserDefaults stringForKey:kHost]);
    NSString *token = readKey();
    if (!base || !validToken(token)) { self.status = @"Not paired"; return; }
    [self start];
    NSURL *url = [base URLByAppendingPathComponent:@"publish"];
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
    r.HTTPMethod = @"POST";
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [r setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:frame options:0 error:NULL];
    __weak SGDeskPublisher *weak = self;
    self.task = [self.session dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = [(NSHTTPURLResponse *)response statusCode];
        dispatch_async(dispatch_get_main_queue(), ^{
            SGDeskPublisher *p = weak;
            p.task = nil;
            if (code == 401 || code == 403 || code == 429 || error) p.failuresUntil = NSProcessInfo.processInfo.systemUptime + (code == 401 || code == 403 ? 60 : 15);
            p.status = !SGFlag(kEnabled, NO) ? @"Off" : code == 401 ? @"Check publisher key" :
                       code >= 200 && code < 300 && !error ? @"Connected" : @"Waiting for relay";
            if (code == 200 && data.length && data.length <= 512) {
                id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                id need = [parsed isKindOfClass:NSDictionary.class] ? parsed[@"needsLyrics"] : nil;
                if ([need isKindOfClass:NSNumber.class] && [need boolValue]) [p submitSheetTo:base token:token forFrame:frame];
            }
        });
    }];
    [self.task resume];
}
- (NSDictionary *)frame {
    SPTPlayerState *state = SGPlayerState();
    SGShownTrack *track = SGShownTrackNow();
    if (!track.current || ![track.uri hasPrefix:@"spotify:track:"] || !track.title.length || !state ||
        (!state.isPlaying && !state.isPaused) || !isfinite(state.duration) || state.duration <= 0 || state.duration > 86400) {
        if (self.sheetTrack) [self clearSheet];
        return @{@"v":@1, @"state":@"idle"};
    }
    NSURL *art = track.artworkURL;
    NSString *cover = [art.scheme isEqualToString:@"https"] && [art.host isEqualToString:@"i.scdn.co"] &&
                      !art.query && !art.fragment && [art.path hasPrefix:@"/image/"] ? art.absoluteString : @"";
    double pos = state.isPaused ? state.positionAsOfTimestamp : state.position;
    double rate = [state respondsToSelector:@selector(playbackSpeed)] ? state.playbackSpeed : 1;
    if (!isfinite(pos)) pos = 0;
    if (!isfinite(rate) || rate < .25 || rate > 4) rate = 1;
    NSString *title = deskTruncate(track.title, 180);
    NSString *artist = deskTruncate(track.artist, 160);
    NSString *lyric = @"", *source = @"";
    NSArray<SGLyricsLink *> *links = nil;
    BOOL lyricEnabled = SGFlag(kShowLyric, NO), full = lyricEnabled && SGFlag(kShowSheet, NO), available = NO;
    NSArray<SGKaraokeLine *> *displayLines = nil;
    if (lyricEnabled) {
        NSString *trackID = SGKaraokePlayingTrack();
        if (trackID && ![trackID isEqualToString:self.lyricTrack]) {
            self.lyricTrack = trackID;
            self.fetchedLines = nil;
            self.fetchedSource = nil;
            self.fetchedLinks = nil;
            self.lyricPending = SGLyricsEnabled();
            if (self.lyricPending) {
                __weak SGDeskPublisher *weak = self;
                deskLyricsFetch(trackID, ^BOOL{
                    return SGFlag(kEnabled, NO) && SGFlag(kShowLyric, NO) && [SGKaraokePlayingTrack() isEqualToString:trackID];
                }, ^(SGLyricsResult *result) {
                    SGDeskPublisher *p = weak;
                    if (![p.lyricTrack isEqualToString:trackID]) return;
                    p.fetchedLines = result.karaokeLines;
                    p.fetchedSource = result.provider;
                    p.fetchedLinks = result.creditLinks;
                    p.lyricPending = NO;
                    p.dirty = YES;
                    [p check];
                });
            }
        }
        source = trackID ? SGLyricsCreditFor(trackID) : nil;
        NSArray<SGKaraokeLine *> *lines = source.length ? SGKaraokeLinesForTrack(trackID) : nil;
        if (source.length) links = SGLyricsCreditLinks(source);
        if ((!lines.count || SGKaraokeLinesTiming(lines) == SGKaraokeTimingNone) && [trackID isEqualToString:self.lyricTrack]) {
            source = self.fetchedSource;
            lines = source.length ? self.fetchedLines : nil;
            links = self.fetchedLinks;
        }
        available = lines.count && SGKaraokeLinesTiming(lines) != SGKaraokeTimingNone;
        if (available) displayLines = lines;
        NSInteger ms = (NSInteger)(pos * 1000) - SGKaraokeDelayMs();
        NSInteger index = ms >= 0 && available ? SGKaraokeLeadLine(lines, ms) : -1;
        if (index >= 0 && (NSUInteger)index < lines.count) {
            SGKaraokeLine *line = lines[(NSUInteger)index];
            if (line.timing != SGKaraokeTimingNone && ms >= line.start && ms <= SGKaraokeSungEnd(line) + 900) {
                lyric = SGKaraokeLineText(line) ?: @"";
                lyric = deskTruncate(lyric, 240);
            }
        }
    }
    NSMutableArray *safeCredits = [NSMutableArray array];
    if (lyric.length || full) for (SGLyricsLink *link in links) {
        NSURL *url = link.url;
        if ([url.scheme isEqualToString:@"https"] && url.host.length && !url.user && !url.password &&
            !url.query && !url.fragment && link.title.length && url.absoluteString.length <= 250) {
            [safeCredits addObject:@{@"label":link.title, @"url":url.absoluteString}];
            if (safeCredits.count >= 2) break;
        }
    }
    if (full && displayLines.count) [self prepareSheet:displayLines forTrack:track.uri source:source credits:safeCredits];
    else if (self.sheetTrack) [self clearSheet];
    NSMutableDictionary *frame = [@{@"v":@1, @"lyric":lyric, @"credits":safeCredits, @"lyricSource":lyric.length ? deskTruncate(source,160) : @"", @"album":deskTruncate(track.album,180), 
             @"sheetKey":self.sheetRevision ? self.sheetKey : @"", @"sheetRevision":self.sheetRevision ?: @"", @"lyricDelay":@(full ? SGKaraokeDelayMs() : 0),
             @"lyricStatus": !lyricEnabled ? @"off" : available ? @"available" : self.lyricPending ? @"pending" : @"missing", @"state":state.isPaused ? @"paused" : @"playing", @"title":title, @"artist":artist, @"art":cover ?: @"",
             @"pos":@(round(fmax(0, fmin(state.duration, pos)) * 1000)), @"duration":@(round(state.duration * 1000)), @"rate":@(rate)} mutableCopy];
    [frame addEntriesFromDictionary:deskPlaybackDetails(state)];
    return frame;
}
- (void)check {
    if (!SGFlag(kEnabled, NO) || self.task) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now < self.failuresUntil || now - self.lastCheck < .28) return;
    self.lastCheck = now;
    NSDictionary *next = [self frame], *last = self.lastFrame;
    BOOL idle = [next[@"state"] isEqual:@"idle"];
    NSTimeInterval elapsed = now - self.lastSent;
    BOOL change = self.dirty || !last;
    for (NSString *key in @[@"state", @"title", @"artist", @"art", @"album", @"nextTitle", @"nextArtist", @"nextAlbum", @"nextArt", @"shuffle", @"repeatMode", @"queuePreviewCount", @"duration", @"rate", @"lyric", @"lyricStatus", @"lyricSource", @"credits", @"sheetKey", @"sheetRevision", @"lyricDelay"]) {
        if (next[key] != last[key] && ![next[key] isEqual:last[key]]) change = YES;
    }
    double predicted = [last[@"pos"] doubleValue];
    if ([last[@"state"] isEqual:@"playing"]) predicted += elapsed * 1000 * [last[@"rate"] doubleValue];
    if (!idle && fabs([next[@"pos"] doubleValue] - predicted) > 1100) change = YES;
    if (!change && (idle || elapsed < 8)) return;
    if (idle && now - self.lastIdle < 1.2) return;
    self.dirty = NO;
    self.lastFrame = next;
    self.lastSent = now;
    if (idle) self.lastIdle = now;
    [self submit:next];
}
- (void)playerStateDidReport:(SPTPlayerState *)state { [self check]; }
- (void)playerStateDidChange:(SPTPlayerState *)state { self.dirty = YES; [self check]; }
- (void)toggle {
    if (!SGFlag(kEnabled, NO)) {
        // Cancel any metadata in flight. The receiver clears its own display if old updates stop.
        [self.task cancel];
        [self clearSheet];
        [self.timer invalidate]; self.timer = nil;
        self.lastFrame = nil; self.lyricTrack = nil; self.fetchedLines = nil; self.fetchedSource = nil; self.fetchedLinks = nil; self.lyricPending = NO;
        self.status = @"Off";
        return;
    }
    self.dirty = YES; self.failuresUntil = 0;
    if (!self.timer) {
        self.timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [publisher check]; }];
        self.timer.tolerance = 0.1 * self.timer.timeInterval;
        [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
    }
    [self check];
}
@end

static void configure(void) {
    if (SGFlag(kEnabled, NO)) { alertInfo(@"Turn sharing off first", @"Stop the feed before changing where it sends playback."); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Pair desk display"
        message:@"Enter the private relay address and its publisher key. Saving these does not turn sharing on."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"HTTPS relay address"; f.keyboardType = UIKeyboardTypeURL;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone; f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.text = [NSUserDefaults.standardUserDefaults stringForKey:kHost];
    }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"Publisher key"; f.secureTextEntry = YES;
        f.autocapitalizationType = UITextAutocapitalizationTypeNone; f.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *weak = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSURL *host = endpoint(weak.textFields.firstObject.text);
        NSString *token = [weak.textFields.lastObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!host || !validToken(token) || !saveKey(token)) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                alertInfo(@"Couldn't save the pairing", @"Check the HTTPS address and publisher key. The display is still off.");
            });
            return;
        }
        [NSUserDefaults.standardUserDefaults setObject:host.absoluteString forKey:kHost];
        publisher.status = @"Ready, sharing off";
    }]];
    [SGTopController() presentViewController:a animated:YES completion:nil];
}
UIViewController *SGDeskDisplaySettingsPage(void) {
    SGModRow *share = SGOptionRow(@"Share now playing", @"Off by default. Turn off before private listening.", kEnabled);
    share.changed = ^(BOOL on) { [publisher toggle]; };
    return [[SGModPage alloc] initWithTitle:@"Desk display" intro:@"Send your current Spotify track to your paired screen. No audio or listening history is sent."
        sections:@[SGSection(nil, @[share, SGOptionRow(@"Show synced lyrics", @"Use your existing Vitrine lyrics sources and send only the current line", kShowLyric), SGOptionRow(@"Send full lyrics", @"Send the timed sheet through your relay to the paired display. Requires Show synced lyrics.", kShowSheet), SGOptionRow(@"Show next track", @"Send the next song’s title and artist to the paired display.", kShowNext), SGOptionRow(@"Send more playback details", @"Send shuffle, repeat, and, with Show next track on, the next album, cover, and available queue count.", kExtraPlayback), SGActionRow(@"Pair relay", @"Set the address and publisher key", ^{ configure(); }),
                      SGStatRow(@"Connection", ^NSString *{ return publisher.status ?: @"Off"; })])]
        footer:@"This switch is separate from Spotify's Private Session. The desk display clears if the phone stops sending updates."];
}
__attribute__((constructor)) static void deskPublisherStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        publisher = [SGDeskPublisher new];
        SGAddPlayerStateObserver(publisher);
        [publisher toggle];
    });
}
