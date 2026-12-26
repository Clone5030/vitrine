// Animated album covers, artist logos and songs by ISRC from Apple Music's catalog. The catalog takes the developer
// token Apple Music's web player carries, so the token is read out of the web player's script and
// kept until it is about to expire. The answers used last are kept in memory. On disk an album cover's address stays for
// a week, and logos and what is said of albums as SGCatalogStore.h says.
#import "Core/SGCore.h"
#import "Core/SGLRU.h"
#import "AnimatedArtwork.h"
#import "SGAlbumAbout.h"
#import "SGCatalogStore.h"

static NSString *const kTokenKey = @"spotifyglass.motion.token";
static NSString *const kBrowse = @"https://music.apple.com/us/browse";
static NSString *const kSearch = @"https://amp-api.music.apple.com/v1/catalog/us/search";
static NSString *const kSafari = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15";
// A token this close to its expiry is read again rather than used.
static const NSTimeInterval kTokenMargin = 3600;

// Main queue only. NSNull is kept for an album or artist that has nothing. The logos are apart, in a cache that iOS empties
// when memory runs low, as one takes 2 MB drawn on a phone; the album covers' addresses are in sg_albumAnswers alone.
static SGLRU<NSString *, id> *sg_kept;
static const NSUInteger kKept = 100;
static NSCache<NSString *, UIImage *> *sg_logos;
static const NSUInteger kLogoBytes = 16 * 1024 * 1024;
static const NSTimeInterval kLogoLife = 30 * 24 * 3600, kAboutLife = 7 * 24 * 3600;
static NSMutableDictionary<NSString *, NSMutableArray *> *sg_waiting;
static NSMutableArray<void (^)(NSString *)> *sg_tokenWaiting;

// An album's answer, its clip's address or that it has none, kept on disk so that an album opened before starts at
// once after a relaunch, without the token and the search. Older answers are asked again.
static const NSTimeInterval kAlbumAnswerLife = 7 * 24 * 3600;
static const NSUInteger kAlbumAnswers = 500;   // past it the oldest fifth goes, as the file is written whole each time

static NSURL *albumAnswersFile(void) {
    static NSURL *file;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        file = [caches URLByAppendingPathComponent:@"Vitrine/Motion/album answers.plist"];
    });
    return file;
}

// Key to {url: the address, "" for none; at: when it was asked}.
static NSMutableDictionary<NSString *, NSDictionary *> *sg_albumAnswers;

static void writeAlbumAnswersAsync(void) {
    static dispatch_queue_t writeQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        writeQueue = dispatch_queue_create("spotifyglass.motion.answers", attr);
    });
    NSDictionary *snapshot = [sg_albumAnswers copy];
    NSURL *file = albumAnswersFile();
    dispatch_async(writeQueue, ^{
        [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [snapshot writeToURL:file atomically:YES];
    });
}

static void keepAlbumAnswer(NSString *key, NSURL *remote) {
    sg_albumAnswers[key] = @{@"url": remote.absoluteString ?: @"", @"at": NSDate.date};
    if (sg_albumAnswers.count > kAlbumAnswers) {
        NSArray<NSString *> *oldest = [sg_albumAnswers keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"at"] compare:b[@"at"]];
        }];
        [sg_albumAnswers removeObjectsForKeys:[oldest subarrayWithRange:NSMakeRange(0, oldest.count - kAlbumAnswers * 4 / 5)]];
    }
    writeAlbumAnswersAsync();
}

// NSNull for an album without a moving cover, nil when that is not known.
static id albumAnswer(NSString *key) {
    NSDictionary *answer = sg_albumAnswers[key];
    if (!answer || -[answer[@"at"] timeIntervalSinceNow] > kAlbumAnswerLife) return nil;
    return [answer[@"url"] length] ? [NSURL URLWithString:answer[@"url"]] ?: NSNull.null : NSNull.null;
}

static void setUp(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sg_kept = [[SGLRU alloc] initWithLimit:kKept];
        sg_logos = [NSCache new];
        sg_logos.totalCostLimit = kLogoBytes;
        sg_albumAnswers = [NSMutableDictionary dictionary];
        NSDictionary *stored = [NSDictionary dictionaryWithContentsOfURL:albumAnswersFile()];
        for (NSString *key in stored) {
            NSDictionary *answer = stored[key];
            NSDate *at = [answer isKindOfClass:NSDictionary.class] ? answer[@"at"] : nil;
            NSString *url = [at isKindOfClass:NSDate.class] ? answer[@"url"] : nil;
            if (![url isKindOfClass:NSString.class] || -at.timeIntervalSinceNow > kAlbumAnswerLife) continue;
            sg_albumAnswers[key] = answer;
        }
        sg_waiting = [NSMutableDictionary dictionary];
        sg_tokenWaiting = [NSMutableArray array];
    });
}

static id dig(id value, NSString *path) {
    for (NSString *key in [path componentsSeparatedByString:@"/"]) {
        if (![value isKindOfClass:NSDictionary.class]) return nil;
        value = value[key];
    }
    return value;
}

static NSString *textOf(NSData *data) {
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

#pragma mark - names

static NSString *plain(NSString *name) {
    NSString *key = [name stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                                              locale:nil].lowercaseString;
    // Punctuation goes without leaving a gap, so "n’" and "n'" both become "n".
    key = [key stringByReplacingOccurrencesOfString:@"[^\\p{L}\\p{N}\\s]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, key.length)];
    key = [key stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, key.length)];
    return [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

NSString *SGMotionNameKey(NSString *name) {
    if (![name isKindOfClass:NSString.class]) return @"";
    // Apple Music adds " - Single" and " - EP" to names Spotify gives bare.
    NSRange dash = [name rangeOfString:@" - "];
    if (dash.location != NSNotFound) name = [name substringToIndex:dash.location];
    NSString *edition = @"\\([^)]*\\)|\\[[^\\]]*\\]";
    NSString *bare = plain([name stringByReplacingOccurrencesOfString:edition withString:@" " options:NSRegularExpressionSearch
                                                                range:NSMakeRange(0, name.length)]);
    // A name that is all brackets keeps them, so it still has a key.
    return bare.length ? bare : plain(name);
}

// The name as it is searched for: without what Spotify adds for an edition ("(Deluxe)", "[Remastered]",
// " - 2011 Remaster"), so a search for an edition finds the standard album too, whose cover may be the one
// that moves. A name that is all edition is searched as it is.
NSString *SGMotionSearchName(NSString *name) {
    if (![name isKindOfClass:NSString.class]) return @"";
    NSString *bare = name;
    NSRange dash = [bare rangeOfString:@" - "];
    if (dash.location != NSNotFound) bare = [bare substringToIndex:dash.location];
    bare = [bare stringByReplacingOccurrencesOfString:@"\\([^)]*\\)|\\[[^\\]]*\\]" withString:@" " options:NSRegularExpressionSearch
                                               range:NSMakeRange(0, bare.length)];
    bare = [bare stringByReplacingOccurrencesOfString:@"\\s+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, bare.length)];
    bare = [bare stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return bare.length ? bare : name;
}

// Apple Music may credit several artists where Spotify names the lead, so either name may hold the
// other as a run of whole words.
static BOOL sameArtist(NSString *a, NSString *b) {
    if (!a.length || !b.length) return NO;
    NSString *x = [NSString stringWithFormat:@" %@ ", a], *y = [NSString stringWithFormat:@" %@ ", b];
    return [x containsString:y] || [y containsString:x];
}

#pragma mark - playlists

static NSArray<NSString *> *linesOf(NSString *playlist) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [playlist componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (trimmed.length) [lines addObject:trimmed];
    }
    return lines;
}

static NSString *firstGroup(NSString *pattern, NSString *text) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    return match ? [text substringWithRange:[match rangeAtIndex:1]] : nil;
}

NSString *SGMotionStreamIn(NSString *master, CGFloat pixels) {
    if (![master isKindOfClass:NSString.class]) return nil;
    NSArray<NSString *> *lines = linesOf(master);
    NSString *best = nil;
    NSInteger bestWidth = 0;
    BOOL bestHEVC = NO;
    for (NSUInteger i = 0; i + 1 < lines.count; i++) {
        if (![lines[i] hasPrefix:@"#EXT-X-STREAM-INF:"] || [lines[i + 1] hasPrefix:@"#"]) continue;
        NSInteger width = [firstGroup(@"RESOLUTION=(\\d+)x\\d+", lines[i]) integerValue];
        if (width <= 0) continue;
        NSString *codecs = firstGroup(@"CODECS=\"([^\"]*)\"", lines[i]);
        BOOL hevc = [codecs hasPrefix:@"hvc1"] || [codecs hasPrefix:@"hev1"];
        BOOL wide = width >= pixels, bestWide = bestWidth >= pixels;
        BOOL better = !best || (wide != bestWide ? wide
                              : width != bestWidth ? (wide ? width < bestWidth : width > bestWidth)
                              : hevc && !bestHEVC);
        if (!better) continue;
        best = lines[i + 1];
        bestWidth = width;
        bestHEVC = hevc;
    }
    return best;
}

NSString *SGMotionWholeFileIn(NSString *media) {
    if (![media isKindOfClass:NSString.class]) return nil;
    NSMutableSet<NSString *> *uris = [NSMutableSet set];
    for (NSString *line in linesOf(media)) {
        NSString *uri = [line hasPrefix:@"#"] ? firstGroup(@"URI=\"([^\"]*)\"", line) : line;
        if (uri) [uris addObject:uri];
    }
    return uris.count == 1 ? uris.anyObject : nil;
}

#pragma mark - requests

static NSMutableURLRequest *requestFor(NSURL *url) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.allowsConstrainedNetworkAccess = SGFlag(SGKeyMotionLowData, NO);
    if ([url.host isEqualToString:@"music.apple.com"]) [request setValue:kSafari forHTTPHeaderField:@"User-Agent"];
    return request;
}

// `parse` runs off the main queue on a 200 answer. `done` gets what it made and the status, 0 for no
// answer at all, on the main queue.
static void fetch(NSURLRequest *request, id (^parse)(NSData *data), void (^done)(id result, NSInteger status)) {
    if (!request.URL) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, 0); });
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = !error && [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id result = status == 200 && data ? parse(data) : nil;
        if (status != 200) SGLog(@"motion: %@%@ failed (%ld, %@)", request.URL.host, request.URL.path, (long)status, SGErrorCode(error));
        dispatch_async(dispatch_get_main_queue(), ^{ done(result, status); });
    }] resume];
}

#pragma mark - token

static NSDictionary *claimsOf(NSString *jwt) {
    NSArray<NSString *> *parts = [jwt isKindOfClass:NSString.class] ? [jwt componentsSeparatedByString:@"."] : nil;
    if (parts.count != 3) return nil;
    NSMutableString *payload = [[[parts[1] stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                                 stringByReplacingOccurrencesOfString:@"_" withString:@"/"] mutableCopy];
    while (payload.length % 4) [payload appendString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:payload options:0];
    id claims = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [claims isKindOfClass:NSDictionary.class] ? claims : nil;
}

static BOOL usable(NSString *jwt) {
    id expiry = claimsOf(jwt)[@"exp"];
    return [expiry isKindOfClass:NSNumber.class] && [expiry doubleValue] - NSDate.date.timeIntervalSince1970 > kTokenMargin;
}

// The script holds several JWTs; the web player's own is the one the catalog takes.
static NSString *tokenIn(NSData *script) {
    NSString *text = textOf(script);
    if (!text) return nil;
    NSRegularExpression *jwt = [NSRegularExpression regularExpressionWithPattern:@"eyJ[A-Za-z0-9_-]+\\.eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+" options:0 error:nil];
    for (NSTextCheckingResult *match in [jwt matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *candidate = [text substringWithRange:match.range];
        if ([claimsOf(candidate)[@"iss"] isEqual:@"AMPWebPlay"]) return candidate;
    }
    return nil;
}

// After a 403 or a 429, or once Apple's page or script came with no token in it, the catalog is left alone this long:
// each lookup meanwhile finds nothing at once and is not kept, so it is asked again once the pause is over. Without it
// every skip sent a search to a catalog that had said to stop, or read the page and the script again.
static const NSTimeInterval kCatalogPause = 600;
static NSDate *sg_catalogPausedUntil;

// The script's name carries a hash that changes with every web player release, so the page names it. A page or script lost
// on the way is asked for again with the next lookup.
static void readToken(void (^done)(NSString *token)) {
    NSURL *browse = [NSURL URLWithString:kBrowse];
    fetch(requestFor(browse), ^id(NSData *data) {
        NSString *html = textOf(data);
        if (!html) return nil;
        NSRange path = [html rangeOfString:@"/assets/index[^\"'\\s>]*\\.js" options:NSRegularExpressionSearch];
        return path.location == NSNotFound ? nil : [NSURL URLWithString:[html substringWithRange:path] relativeToURL:browse].absoluteURL;
    }, ^(NSURL *script, NSInteger status) {
        if (!script) {
            SGLog(@"motion: no web player script on the browse page (%ld)", (long)status);
            if (status == 200) sg_catalogPausedUntil = [NSDate dateWithTimeIntervalSinceNow:kCatalogPause];
            done(nil);
            return;
        }
        fetch(requestFor(script), ^id(NSData *data) { return tokenIn(data); }, ^(NSString *token, NSInteger scriptStatus) {
            SGLog(@"motion: token %@ in %@", token ? @"found" : @"not found", script.lastPathComponent);
            if (!token && scriptStatus == 200) sg_catalogPausedUntil = [NSDate dateWithTimeIntervalSinceNow:kCatalogPause];
            done(token);
        });
    });
}

static void withToken(void (^use)(NSString *token)) {
    NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:kTokenKey];
    if (usable(stored)) {
        use(stored);
        return;
    }
    [sg_tokenWaiting addObject:[use copy]];
    if (sg_tokenWaiting.count > 1) return;
    readToken(^(NSString *token) {
        if (token) [NSUserDefaults.standardUserDefaults setObject:token forKey:kTokenKey];
        NSArray<void (^)(NSString *)> *waiting = [sg_tokenWaiting copy];
        [sg_tokenWaiting removeAllObjects];
        for (void (^waiter)(NSString *) in waiting) waiter(token);
    });
}

// Another request may have read a new token since this one was sent; that one stays.
static void forgetToken(NSString *token) {
    if ([[NSUserDefaults.standardUserDefaults stringForKey:kTokenKey] isEqualToString:token])
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kTokenKey];
}

#pragma mark - catalog

static NSString *escaped(NSString *value) {
    static NSCharacterSet *unreserved;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unreserved = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:unreserved] ?: @"";
}

// The array at `path` in the catalog's answer, empty when it has none; `answered` is NO when the catalog
// could not be asked, so the caller does not remember the absence. A refused token is read again once.
static void askCatalog(NSString *address, NSString *path, BOOL renew, void (^done)(NSArray *found, BOOL answered)) {
    if (sg_catalogPausedUntil.timeIntervalSinceNow > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(nil, NO); });
        return;
    }
    withToken(^(NSString *token) {
        if (!token) {
            done(nil, NO);
            return;
        }
        NSMutableURLRequest *request = requestFor([NSURL URLWithString:address]);
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
        // The catalog refuses the web player's token without the web player's origin.
        [request setValue:@"https://music.apple.com" forHTTPHeaderField:@"Origin"];
        fetch(request, ^id(NSData *data) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            // Anything else that came with a 200 is not the catalog's answer, and says nothing of what it has.
            if (!dig(json, [path componentsSeparatedByString:@"/"].firstObject)) return nil;
            id found = dig(json, path);
            return [found isKindOfClass:NSArray.class] ? found : @[];
        }, ^(NSArray *found, NSInteger status) {
            if (status == 401 && renew) {
                SGLog(@"motion: token refused, reading it again");
                forgetToken(token);
                askCatalog(address, path, NO, done);
                return;
            }
            if (status == 403 || status == 429) {
                sg_catalogPausedUntil = [NSDate dateWithTimeIntervalSinceNow:kCatalogPause];
                SGLog(@"motion: the catalog answered %ld, not asked for %.0f minutes", (long)status, kCatalogPause / 60);
            }
            done(found, found != nil);
        });
    });
}

static void search(NSString *type, NSString *term, NSString *extend, BOOL renew, void (^done)(NSArray *found, BOOL answered)) {
    NSString *address = [NSString stringWithFormat:@"%@?term=%@&types=%@&limit=10&extend=%@", kSearch, escaped(term), type, extend];
    askCatalog(address, [NSString stringWithFormat:@"results/%@/data", type], renew, done);
}

// Runs `look` for a key whose answer is not in memory, once for all who ask meanwhile. `look` calls `answer` exactly once;
// `keep` is NO for a failure worth asking again, and `kept` tells the callers.
static void lookUp(NSString *key, void (^done)(id value, BOOL kept), void (^look)(void (^answer)(id value, BOOL keep))) {
    setUp();
    id kept = sg_kept[key] ?: [sg_logos objectForKey:key] ?: albumAnswer(key);
    if (kept) {
        done(kept == NSNull.null ? nil : kept, YES);
        return;
    }
    NSMutableArray *waiting = sg_waiting[key];
    if (waiting) {
        [waiting addObject:[done copy]];
        return;
    }
    NSMutableArray *callers = [NSMutableArray arrayWithObject:[done copy]];
    sg_waiting[key] = callers;
    look(^(id value, BOOL keep) {
        // A choice of edition made meanwhile took the key back (SGMotionSetAlbumEdition): those who asked before it
        // get their answer, and it is not kept.
        if (sg_waiting[key] == callers) {
            [sg_waiting removeObjectForKey:key];
            if (keep && [key hasPrefix:@"album\n"]) keepAlbumAnswer(key, value);
            else if (keep && [value isKindOfClass:UIImage.class]) {
                CGSize size = [value size];
                [sg_logos setObject:value forKey:key cost:(NSUInteger)(size.width * size.height * 4)];
            } else if (keep) sg_kept[key] = value ?: NSNull.null;
        }
        for (void (^caller)(id, BOOL) in [callers copy]) caller(value, keep);
    });
}

#pragma mark - albums

// The albums the catalog finds under the artist and the name; nil when it could not be asked. Not kept, as ten albums'
// answers are large, but those who ask while it is out share it: an album's page asks for the cover and what is said.
static void findAlbums(NSString *artist, NSString *album, void (^done)(NSArray *found)) {
    NSString *term = [NSString stringWithFormat:@"%@ %@", artist, SGMotionSearchName(album)];
    lookUp([@"found\n" stringByAppendingString:term], ^(id found, BOOL kept) { done(found); }, ^(void (^answer)(id, BOOL)) {
        search(@"albums", term, @"editorialVideo", YES, ^(NSArray *found, BOOL answered) {
            answer(answered ? found ?: @[] : nil, NO);
        });
    });
}

// The attributes of those that are the artist's album in some edition, the ones named `exact` first. Editions share a
// key (Midnights and Midnights (3am Edition), clean and explicit), and only one of them may have what is looked for.
static NSArray<NSDictionary *> *editionsIn(NSArray *found, NSString *artist, NSString *album, NSString *exact) {
    NSString *artistKey = SGMotionNameKey(artist), *albumKey = SGMotionNameKey(album);
    NSMutableArray *named = [NSMutableArray array], *others = [NSMutableArray array];
    for (id result in found) {
        id attributes = dig(result, @"attributes"), name = dig(attributes, @"name");
        if (![name isKindOfClass:NSString.class] || !sameArtist(artistKey, SGMotionNameKey(dig(attributes, @"artistName")))) continue;
        if ([plain(name) isEqualToString:plain(exact)]) [named addObject:attributes];
        else if ([SGMotionNameKey(name) isEqualToString:albumKey]) [others addObject:attributes];
    }
    return [named arrayByAddingObjectsFromArray:others];
}

void SGMotionAlbumAbout(NSString *artist, NSString *album, void (^done)(SGAlbumAbout *about, BOOL answered)) {
    if (!SGMotionNameKey(artist).length || !SGMotionNameKey(album).length) {
        done(nil, YES);   // nothing to look up by, now or later
        return;
    }
    NSString *key = [NSString stringWithFormat:@"about\n%@\n%@", SGMotionNameKey(artist), plain(album)];
    void (^ask)(void (^)(id, BOOL)) = ^(void (^answer)(id, BOOL)) {
        findAlbums(artist, album, ^(NSArray *found) {
            // By the album's own name, not the edition chosen for its cover. Another edition's genre is the album's too, but
            // its note tells of what that edition adds, so a note comes from the same name or from one with no edition.
            SGAlbumAbout *best = nil;
            for (NSDictionary *attributes in editionsIn(found, artist, album, album)) {
                NSString *name = attributes[@"name"];
                BOOL edition = [name rangeOfString:@"[(\\[]" options:NSRegularExpressionSearch].location != NSNotFound;
                SGAlbumAbout *about = [SGAlbumAbout aboutIn:attributes];
                if (edition && ![plain(name) isEqualToString:plain(album)]) about = about.genreAlone;
                if (about && (!best || about.teaser)) best = about;
                if (best.teaser) break;
            }
            if (found) SGCatalogSave(key, best.plist);
            answer(best, found != nil);
        });
    };
    lookUp(key, done, ^(void (^answer)(id, BOOL)) {
        SGCatalogRead(key, kAboutLife, ^id(id saved) { return [SGAlbumAbout aboutInPlist:saved]; }, ^(SGAlbumAbout *about, BOOL found) {
            if (found) answer(about, YES);
            else ask(answer);
        });
    });
}

#pragma mark - album covers

static NSString *videoOf(NSDictionary *editorialVideo, SGMotionShape shape) {
    NSArray<NSString *> *names = shape == SGMotionTall
        ? @[@"motionTallVideo3x4", @"motionDetailTall", @"motionSquareVideo1x1", @"motionDetailSquare"]
        : @[@"motionSquareVideo1x1", @"motionDetailSquare"];
    for (NSString *name in names) {
        id video = dig(editorialVideo, [name stringByAppendingString:@"/video"]);
        if ([video isKindOfClass:NSString.class] && [video length]) return video;
    }
    return nil;
}

// What `pick` finds in the playlist, resolved: NSNull for a playlist without it, nil for a body that is no playlist, as
// an error page sent with a 200 is.
static id namedIn(NSData *data, NSURL *playlist, NSString *(^pick)(NSString *text)) {
    NSString *text = textOf(data);
    if (![text hasPrefix:@"#EXTM3U"]) return nil;
    NSString *uri = pick(text);
    return (uri ? [NSURL URLWithString:uri relativeToURL:playlist].absoluteURL : nil) ?: (id)NSNull.null;
}

// The master playlist names a stream per size and codec; the chosen stream's playlist names one file.
static void wholeFileOf(NSURL *master, CGFloat pixels, void (^answer)(id file, BOOL keep)) {
    fetch(requestFor(master), ^id(NSData *data) {
        return namedIn(data, master, ^(NSString *text) { return SGMotionStreamIn(text, pixels); });
    }, ^(id stream, NSInteger status) {
        if (![stream isKindOfClass:NSURL.class]) {
            answer(nil, stream != nil);
            return;
        }
        fetch(requestFor(stream), ^id(NSData *data) {
            return namedIn(data, stream, ^(NSString *text) { return SGMotionWholeFileIn(text); });
        }, ^(id file, NSInteger streamStatus) {
            answer([file isKindOfClass:NSURL.class] ? file : nil, file != nil);
        });
    });
}

// The edition chosen per album: "artist key\nalbum key" to the edition's name in the catalog.
static NSString *const kEditionsKey = @"spotifyglass.motion.editions";

static NSString *editionKey(NSString *artist, NSString *album) {
    return [NSString stringWithFormat:@"%@\n%@", SGMotionNameKey(artist), SGMotionNameKey(album)];
}

NSString *SGMotionChosenEdition(NSString *artist, NSString *album) {
    id name = [NSUserDefaults.standardUserDefaults dictionaryForKey:kEditionsKey][editionKey(artist, album)];
    return [name isKindOfClass:NSString.class] ? name : nil;
}

void SGMotionAlbumCover(NSString *uri, NSString *artist, NSString *album, SGMotionShape shape, CGFloat pixels, BOOL ahead, void (^done)(NSURL *file)) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGMotionAlbumCover(uri, artist, album, shape, pixels, ahead, done); });
        return;
    }
    NSString *artistKey = SGMotionNameKey(artist), *albumKey = SGMotionNameKey(album);
    if (!artistKey.length || !albumKey.length) {
        done(nil);
        return;
    }
    NSString *key = [NSString stringWithFormat:@"album\n%ld\n%@\n%@", (long)shape, artistKey, albumKey];
    // The remote file is what is kept: the store may drop its local copy later in the launch.
    lookUp(key, ^(NSURL *remote, BOOL kept) { SGMotionFile(remote, ahead, done); }, ^(void (^answer)(id, BOOL)) {
        findAlbums(artist, album, ^(NSArray *found) {
            if (!found) {
                answer(nil, NO);
                return;
            }
            NSString *video = nil;
            for (NSDictionary *attributes in editionsIn(found, artist, album, SGMotionChosenEdition(artist, album) ?: album)) {
                video = videoOf(attributes[@"editorialVideo"], shape);
                if (video) break;
            }
            NSURL *master = video ? [NSURL URLWithString:video] : nil;
            SGLog(@"motion: %@ by %@ has %@", SGLogName(uri, album), SGLogName(uri, artist), master ? @"an animated cover" : @"no animated cover");
            if (!master) {
                answer(nil, YES);
                return;
            }
            wholeFileOf(master, pixels, answer);
        });
    });
}

void SGMotionSmallCover(NSString *artist, NSString *album, void (^done)(NSURL *file, BOOL answered)) {
    setUp();
    // Nothing to look up by, now or later.
    if (!SGMotionNameKey(artist).length || !SGMotionNameKey(album).length) {
        done(nil, YES);
        return;
    }
    NSString *key = editionKey(artist, album);
    // A tall cover may be a square one, so an album known to have no tall one has none at all.
    if (albumAnswer([NSString stringWithFormat:@"album\n%ld\n%@", (long)SGMotionTall, key]) == NSNull.null) {
        done(nil, YES);
        return;
    }
    SGMotionAlbumCover(nil, artist, album, SGMotionSquare, 1, NO, ^(NSURL *file) {
        done(file, file || albumAnswer([NSString stringWithFormat:@"album\n%ld\n%@", (long)SGMotionSquare, key]));
    });
}

void SGMotionSetAlbumEdition(NSString *artist, NSString *album, NSString *edition) {
    setUp();
    NSString *key = editionKey(artist, album);
    NSMutableDictionary *chosen = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kEditionsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    chosen[key] = edition;
    [NSUserDefaults.standardUserDefaults setObject:chosen forKey:kEditionsKey];
    // The answers kept for the album are the other edition's, in memory and on disk.
    for (SGMotionShape shape = SGMotionSquare; shape <= SGMotionTall; shape++) {
        NSString *kept = [NSString stringWithFormat:@"album\n%ld\n%@", (long)shape, key];
        [sg_waiting removeObjectForKey:kept];
        [sg_albumAnswers removeObjectForKey:kept];
    }
    writeAlbumAnswersAsync();
}

void SGMotionAlbumEditions(NSString *artist, NSString *album, void (^done)(NSArray<NSString *> *names)) {
    findAlbums(artist, album, ^(NSArray *found) {
        // Clean and explicit, or two regions' copies, carry one clip under one name: each clip and each name once.
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (NSDictionary *attributes in editionsIn(found, artist, album, album)) {
            NSString *name = attributes[@"name"], *video = videoOf(attributes[@"editorialVideo"], SGMotionTall);
            if (!video || [seen containsObject:video] || [seen containsObject:plain(name)]) continue;
            [seen addObject:video];
            [seen addObject:plain(name)];
            [names addObject:name];
        }
        done(found ? names : nil);
    });
}

#pragma mark - artist logos

// The URL is a template ending in {w}x{h}bb.jpg; the same image comes as a PNG with its transparency.
static NSURL *logoURL(id logo, CGFloat pixels) {
    id url = dig(logo, @"url"), width = dig(logo, @"width"), height = dig(logo, @"height");
    if (![url isKindOfClass:NSString.class] || ![width isKindOfClass:NSNumber.class] || ![height isKindOfClass:NSNumber.class]) return nil;
    if ([width doubleValue] <= 0 || [height doubleValue] <= 0) return nil;
    long w = MAX(1, lround(pixels)), h = MAX(1, lround(pixels * [height doubleValue] / [width doubleValue]));
    NSString *filled = [[url stringByReplacingOccurrencesOfString:@"{w}" withString:@(w).stringValue]
                        stringByReplacingOccurrencesOfString:@"{h}" withString:@(h).stringValue];
    if ([filled hasSuffix:@".jpg"]) filled = [[filled substringToIndex:filled.length - 4] stringByAppendingString:@".png"];
    return [NSURL URLWithString:filled];
}

void SGMotionArtistLogo(NSString *artist, CGFloat pixels, void (^done)(UIImage *logo)) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGMotionArtistLogo(artist, pixels, done); });
        return;
    }
    NSString *artistKey = SGMotionNameKey(artist);
    if (!artistKey.length) {
        done(nil);
        return;
    }
    NSString *key = [NSString stringWithFormat:@"logo\n%ld\n%@", lround(pixels), artistKey];
    void (^ask)(void (^)(id, BOOL)) = ^(void (^answer)(id, BOOL)) {
        search(@"artists", artist, @"editorialArtwork", YES, ^(NSArray *found, BOOL answered) {
            if (!answered) {
                answer(nil, NO);
                return;
            }
            NSURL *url = nil;
            for (id result in found) {
                id attributes = dig(result, @"attributes");
                if (![SGMotionNameKey(dig(attributes, @"name")) isEqualToString:artistKey]) continue;
                url = logoURL(dig(attributes, @"editorialArtwork/musicContentColorLogoTrimmed"), pixels);
                break;
            }
            SGLog(@"motion: %@ has %@", artist, url ? @"a logo" : @"no logo");
            if (!url) {
                SGCatalogSave(key, nil);
                answer(nil, YES);
                return;
            }
            fetch(requestFor(url), ^id(NSData *data) {
                UIImage *logo = [UIImage imageWithData:data];
                if (logo) SGCatalogSave(key, data);
                return logo;
            }, ^(UIImage *logo, NSInteger status) { answer(logo, logo != nil); });
        });
    };
    lookUp(key, ^(id logo, BOOL kept) { done(logo); }, ^(void (^answer)(id, BOOL)) {
        SGCatalogRead(key, kLogoLife, ^id(id saved) { return [saved isKindOfClass:NSData.class] ? [UIImage imageWithData:saved] : nil; }, ^(UIImage *logo, BOOL found) {
            if (found) answer(logo, YES);
            else ask(answer);
        });
    });
}

#pragma mark - recordings

// The catalog's songs with this ISRC, for iOS's Music Haptics: the recording itself, not a search by name.
void SGMotionSongsWithISRC(NSString *isrc, void (^done)(NSArray *songs)) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGMotionSongsWithISRC(isrc, done); });
        return;
    }
    if (!isrc.length) {
        done(nil);
        return;
    }
    lookUp([@"isrc\n" stringByAppendingString:isrc], ^(id songs, BOOL kept) { done(songs); }, ^(void (^answer)(id, BOOL)) {
        // The phone's own country first, as Apple sells some recordings only there; then the US catalog.
        NSString *region = NSLocale.currentLocale.countryCode.lowercaseString;
        if (![region rangeOfString:@"^[a-z]{2}$" options:NSRegularExpressionSearch].length) region = @"us";
        // filter[isrc] and fields[songs], the brackets escaped: iOS before 17 makes no URL of them bare.
        NSString *(^addressIn)(NSString *) = ^NSString *(NSString *storefront) {
            return [NSString stringWithFormat:@"https://amp-api.music.apple.com/v1/catalog/%@/songs?filter%%5Bisrc%%5D=%@&fields%%5Bsongs%%5D=isrc,durationInMillis,hasHaptics",
                    storefront, escaped(isrc)];
        };
        askCatalog(addressIn(region), @"data", YES, ^(NSArray *found, BOOL answered) {
            if (found.count || [region isEqualToString:@"us"]) {
                answer(found, answered);
                return;
            }
            askCatalog(addressIn(@"us"), @"data", YES, ^(NSArray *inUS, BOOL answeredInUS) { answer(inUS, answeredInUS); });
        });
    });
}
