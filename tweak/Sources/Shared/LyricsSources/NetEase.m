// Word timing from NetEase Cloud Music, for the tracks the other sources only line-time, e.g. most
// of Eminem. It has no text of its own to offer Spotify's page, only the time of every word, so it
// earns its place at the end of the order rather than the front. Searched by title, artist and
// length; NetEase censors swear words with asterisks.
#import "Core/SGCore.h"
#import "LyricsSources.h"

static const NSTimeInterval kTimeout = 3;
// A NetEase recording is only taken when its length is this close to the track's, so the words fall
// on the same beat.
static const NSInteger kLengthSlack = 3;
static const NSUInteger kTriedSongs = 3;

// A song's length in whole seconds, 0 when its duration is missing or null.
static NSInteger lengthOf(NSDictionary *song) {
    id duration = song[@"duration"];
    return [duration respondsToSelector:@selector(integerValue)] ? [duration integerValue] / 1000 : 0;
}

// `parse` reads the reply on the session's queue, nil for one that is no dictionary; `done` gets what it returns, on the main queue.
static void get(NSString *path, NSDictionary<NSString *, NSString *> *query, id (^parse)(NSDictionary *root), void (^done)(id parsed)) {
    NSURLComponents *url = [NSURLComponents componentsWithString:[@"https://music.163.com/api/" stringByAppendingString:path]];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    [query enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [items addObject:[NSURLQueryItem queryItemWithName:name value:value]];
    }];
    url.queryItems = items;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:kTimeout];
    [request setValue:@"https://music.163.com" forHTTPHeaderField:@"Referer"];
    // NetEase sets a cookie (NMTID) on its first answer, and a search sent with it comes back with other songs
    // altogether, another set each time. Without this only the first search of an install found anything (issue #264).
    request.HTTPShouldHandleCookies = NO;
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        SGLyricsNoteReply(response, error);
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (error || !root) SGLog(@"netease: %@ failed: status %ld, error %@", path, (long)[(NSHTTPURLResponse *)response statusCode], SGErrorCode(error));
        id code = [root isKindOfClass:NSDictionary.class] ? root[@"code"] : nil;
        if (!root || ([code isKindOfClass:NSNumber.class] && [code integerValue] != 200)) SGLyricsNoteRefusal(@"netease");
        id parsed = parse([root isKindOfClass:NSDictionary.class] ? root : nil);
        dispatch_async(dispatch_get_main_queue(), ^{ done(parsed); });
    }] resume];
}

// [43060,3600](43060,120,0)To (43180,330,0)seize (43510,420,0)everything …
// A line's start and length in ms, then each piece's start and length before its text. A piece not
// ending in a space runs on into the next one ("wanted" "…"), as in richsync. KuGou's KRC is written
// the same way, its pieces in <> and timed from the start of their line instead of the track's.
NSArray<SGKaraokeLine *> *SGLyricsPieceLines(NSString *body, BOOL krc) {
    static NSRegularExpression *header, *yrcPiece, *krcPiece;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        header = [NSRegularExpression regularExpressionWithPattern:@"^\\[(\\d+),(\\d+)\\]" options:0 error:nil];
        yrcPiece = [NSRegularExpression regularExpressionWithPattern:@"\\((\\d+),(\\d+),-?\\d+\\)" options:0 error:nil];
        krcPiece = [NSRegularExpression regularExpressionWithPattern:@"<(\\d+),(\\d+),-?\\d+>" options:0 error:nil];
    });
    NSRegularExpression *piece = krc ? krcPiece : yrcPiece;
    NSMutableArray<SGKaraokeLine *> *lines = [NSMutableArray array];
    for (NSString *row in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSTextCheckingResult *head = [header firstMatchInString:row options:0 range:NSMakeRange(0, row.length)];
        if (!head) continue;
        NSArray<NSTextCheckingResult *> *pieces = [piece matchesInString:row options:0 range:NSMakeRange(NSMaxRange(head.range), row.length - NSMaxRange(head.range))];
        NSInteger lineStart = [row substringWithRange:[head rangeAtIndex:1]].integerValue;
        NSMutableArray<SGKaraokePiece *> *timed = [NSMutableArray array];
        for (NSUInteger i = 0; i < pieces.count; i++) {
            NSUInteger from = NSMaxRange(pieces[i].range), to = i + 1 < pieces.count ? pieces[i + 1].range.location : row.length;
            NSString *raw = [row substringWithRange:NSMakeRange(from, to - from)];
            SGKaraokePiece *piece = [SGKaraokePiece new];
            piece.text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            piece.start = [row substringWithRange:[pieces[i] rangeAtIndex:1]].integerValue + (krc ? lineStart : 0);
            // A piece of no length is still shown, for a moment.
            piece.end = piece.start + MAX([row substringWithRange:[pieces[i] rangeAtIndex:2]].integerValue, 1);
            // A space ends the word after the piece, even one in front of it.
            piece.spaceAfter = raw.length > piece.text.length;
            [timed addObject:piece];
        }
        SGKaraokeLine *line = SGKaraokePieceLine(timed, lineStart, lineStart + [row substringWithRange:[head rangeAtIndex:2]].integerValue);
        if (line) [lines addObject:line];
    }
    return lines.count ? lines : nil;
}

NSArray<SGKaraokeLine *> *SGNetEaseLines(NSString *yrc, NSString *lrc) {
    NSArray<SGKaraokeLine *> *lines = SGLyricsPieceLines(yrc, NO);
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (NSString *row in [lrc componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        [texts addObject:[row stringByReplacingOccurrencesOfString:@"^(\\[[^\\]]*\\])+" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, row.length)]];
    }
    return SGKaraokeSpacedLines(lines, texts, NO) ?: lines;
}

static NSString *stringIn(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

static void tryLyrics(NSArray<NSString *> *songs, NSUInteger index, void (^done)(NSArray<SGKaraokeLine *> *)) {
    if (index >= songs.count) {
        done(nil);
        return;
    }
    get(@"song/lyric/v1", @{@"id": songs[index], @"lv": @"1", @"yv": @"1", @"tv": @"-1"}, ^id(NSDictionary *root) {
        id yrc = [root[@"yrc"] isKindOfClass:NSDictionary.class] ? root[@"yrc"][@"lyric"] : nil;
        id lrc = [root[@"lrc"] isKindOfClass:NSDictionary.class] ? root[@"lrc"][@"lyric"] : nil;
        return [yrc isKindOfClass:NSString.class] ? SGNetEaseLines(yrc, [lrc isKindOfClass:NSString.class] ? lrc : nil) : nil;
    }, ^(NSArray<SGKaraokeLine *> *lines) {
        if (lines) {
            SGLog(@"netease: song %@ has %lu word timed lines", songs[index], (unsigned long)lines.count);
            done(lines);
        } else {
            tryLyrics(songs, index + 1, done);
        }
    });
}

// Every name NetEase has for the song: its own, and those it lists beside it (a translation, a romanised title).
static NSArray<NSString *> *titlesOf(NSDictionary *song) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    if (stringIn(song[@"name"])) [titles addObject:stringIn(song[@"name"])];
    for (NSString *key in @[@"alias", @"transNames"]) {
        for (id name in [song[key] isKindOfClass:NSArray.class] ? song[key] : @[]) if ([name isKindOfClass:NSString.class]) [titles addObject:name];
    }
    return titles;
}

static NSArray<NSString *> *artistsOf(NSDictionary *song) {
    NSMutableArray<NSString *> *artists = [NSMutableArray array];
    for (NSDictionary *credited in [song[@"artists"] isKindOfClass:NSArray.class] ? song[@"artists"] : @[]) {
        NSString *name = [credited isKindOfClass:NSDictionary.class] ? stringIn(credited[@"name"]) : nil;
        if (name) [artists addObject:name];
    }
    return artists;
}

SGLyricsAsk SGNetEaseAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    void (^answer)(NSArray<SGKaraokeLine *> *) = ^(NSArray<SGKaraokeLine *> *lines) {
        if (!lines.count) {
            done(nil);
            return;
        }
        SGLyricsResult *result = [SGLyricsResult new];
        result.wordTimed = result.synced = YES;
        result.karaokeLines = lines;
        done(SGLyricsWithoutCredits(result, query.title, query.artist, NULL));
    };
    NSString *lead = [query.artist componentsSeparatedByString:@" feat"].firstObject.lowercaseString;
    NSString *title = query.title;
    NSInteger seconds = query.seconds;
    if (!title.length || !lead.length || seconds <= 0) {
        answer(nil);
        return;
    }
    get(@"search/get", @{@"s": [NSString stringWithFormat:@"%@ %@", title, lead], @"type": @"1", @"limit": @"10"}, ^id(NSDictionary *root) { return root; }, ^(NSDictionary *root) {
        id songs = [root[@"result"] isKindOfClass:NSDictionary.class] ? root[@"result"][@"songs"] : nil;
        // The search also answers with the artist's other songs, some as long as the track to the second, so the title
        // counts as well.
        NSArray<NSDictionary *> *fitting = SGLyricsBestFirst([songs isKindOfClass:NSArray.class] ? songs : @[], SGLyricsFitUnread, ^SGLyricsFit(NSDictionary *song) {
            if (![song isKindOfClass:NSDictionary.class] || !stringIn(song[@"id"]).length) return SGLyricsFitNone;
            NSInteger length = lengthOf(song);
            NSArray<NSString *> *artists = artistsOf(song), *titles = titlesOf(song);
            if (length <= 0 || labs(length - seconds) > kLengthSlack || !artists.count || !titles.count) return SGLyricsFitNone;
            return SGLyricsRecordFit(titles, artists, title, lead);
        }, ^NSInteger(NSDictionary *song) { return labs(lengthOf(song) - seconds); });
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (NSDictionary *song in fitting) {
            [ids addObject:stringIn(song[@"id"])];
            if (ids.count >= kTriedSongs) break;
        }
        if (!ids.count) SGLog(@"netease: no recording of %@ within %lds of %lds among %lu", SGLyricsLogName(query), (long)kLengthSlack, (long)seconds, (unsigned long)([songs isKindOfClass:NSArray.class] ? [songs count] : 0));
        tryLyrics(ids, 0, answer);
    });
};
