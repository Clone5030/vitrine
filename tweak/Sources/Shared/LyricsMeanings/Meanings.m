#import "Core/SGLRU.h"
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Headers/SPTPlayer.h"
#import "Meanings.h"
#import "Shared/LyricsSources/LyricsSources.h"

static NSString *const kReferents = @"https://genius.com/api/referents";
static const NSUInteger kMostPages = 5, kPerPage = 50;
// Shorter than this, a fragment found inside a line is more likely a common phrase than the line.
static const NSUInteger kLeastContained = 10;
static const double kLeastShared = 0.75;
// Tracks whose meanings stay in memory, past which the least recently used goes: a long listening session
// would otherwise keep every song's annotations.
static const NSUInteger kKeptTracks = 40;

@implementation SGLyricsMeaning
@end

SGLyricsMeaningsLevel SGLyricsMeaningsShown(void) {
    NSInteger level = SGInt(SGKeyLyricsMeanings, SGLyricsMeaningsOff);
    return level >= SGLyricsMeaningsOff && level <= SGLyricsMeaningsAll ? level : SGLyricsMeaningsOff;
}

SGModRow *SGLyricsMeaningsRow(void) {
    SGModRow *row = SGChoiceRow(@"Line meanings", nil, SGKeyLyricsMeanings,
                                @[@"Off", @"From the artist", @"Artist and editors", @"Everyone"], SGLyricsMeaningsOff);
    row.choiceFooter = @"Explanations from Genius. Tap the bubble after a line, or hold the line.";
    return row;
}

#pragma mark - text

static NSArray<NSString *> *wordsOf(NSString *text) {
    return [text componentsSeparatedByString:@" "];
}

// `wordsA` and `wordsB` are wordsOf(a) and wordsOf(b), split once by the caller rather than for every pair.
static BOOL sameLine(NSString *a, NSArray<NSString *> *wordsA, NSString *b, NSArray<NSString *> *wordsB) {
    if (!a.length || !b.length) return NO;
    if ([a isEqualToString:b]) return YES;
    if (MIN(a.length, b.length) >= kLeastContained && ([a containsString:b] || [b containsString:a])) return YES;
    if (MIN(wordsA.count, wordsB.count) < 4) return NO;
    NSCountedSet *left = [[NSCountedSet alloc] initWithArray:wordsA];
    NSUInteger shared = 0;
    for (NSString *word in wordsB) {
        if (![left countForObject:word]) continue;
        [left removeObject:word];
        shared++;
    }
    return (double)shared / MAX(wordsA.count, wordsB.count) >= kLeastShared;
}

// A fragment's lines as they can be matched, the [Chorus] headings left out.
static NSArray<NSString *> *fragmentLines(NSString *fragment) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *row in [fragment componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *trimmed = [row stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([trimmed hasPrefix:@"["] && [trimmed hasSuffix:@"]"]) continue;
        NSString *text = SGLyricsFoldedText(trimmed);
        if (text.length) [lines addObject:text];
    }
    return lines;
}

#pragma mark - Genius

static NSDictionary<NSString *, NSString *> *headers(void) {
    return @{@"User-Agent": @"Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
             @"Accept": @"application/json"};
}

static void getJSON(NSString *base, NSDictionary<NSString *, NSString *> *query, void (^done)(NSDictionary *response)) {
    NSURLComponents *url = [NSURLComponents componentsWithString:base];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    [query enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [items addObject:[NSURLQueryItem queryItemWithName:name value:value]];
    }];
    url.queryItems = items;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:10];
    [headers() enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [request setValue:value forHTTPHeaderField:name];
    }];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *reply, NSError *error) {
        NSInteger status = [reply isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)reply).statusCode : 0;
        id root = !error && status < 400 && data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id response = [root isKindOfClass:NSDictionary.class] ? root[@"response"] : nil;
        if (![response isKindOfClass:NSDictionary.class]) {
            SGLog(@"meanings: %@ answered %ld, error %@", url.path, (long)status, SGErrorCode(error));
            response = nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(response); });
    }] resume];
}

static NSString *stringIn(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

// Genius sends null for some flags, and NSNull has no boolValue.
static BOOL truthy(id value) {
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

// By the annotation, not the referent: a referent the artist spoke to is "verified" as a whole, the
// editors' annotations under it too.
static SGLyricsMeaningAuthor authorOf(NSDictionary *annotation) {
    NSString *state = stringIn(annotation[@"state"]);
    if (truthy(annotation[@"verified"]) || [state isEqualToString:@"verified"]) return SGLyricsMeaningByArtist;
    if ([state isEqualToString:@"accepted"]) return SGLyricsMeaningByEditors;
    return SGLyricsMeaningByCommunity;
}

static void addMeanings(NSDictionary *response, NSMutableArray<SGLyricsMeaning *> *into) {
    id referents = response[@"referents"];
    for (NSDictionary *referent in [referents isKindOfClass:NSArray.class] ? referents : @[]) {
        if (![referent isKindOfClass:NSDictionary.class] || truthy(referent[@"is_description"])) continue;
        NSString *fragment = stringIn(referent[@"fragment"]);
        id annotations = referent[@"annotations"];
        if (!fragment.length || ![annotations isKindOfClass:NSArray.class]) continue;
        for (NSDictionary *annotation in annotations) {
            if (![annotation isKindOfClass:NSDictionary.class] || truthy(annotation[@"deleted"])) continue;
            if ([stringIn(annotation[@"state"]) isEqualToString:@"rejected"]) continue;
            id body = annotation[@"body"];
            NSString *text = [stringIn([body isKindOfClass:NSDictionary.class] ? body[@"plain"] : nil)
                              stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!text.length) continue;
            SGLyricsMeaning *meaning = [SGLyricsMeaning new];
            meaning.fragment = fragment;
            meaning.body = text;
            meaning.author = authorOf(annotation);
            meaning.url = stringIn(annotation[@"share_url"]) ?: stringIn(referent[@"url"]);
            [into addObject:meaning];
        }
    }
}

static void fetchReferents(NSNumber *song, NSUInteger page, NSMutableArray<SGLyricsMeaning *> *into, void (^done)(BOOL complete)) {
    getJSON(kReferents, @{@"song_id": song.stringValue, @"text_format": @"plain",
                          @"per_page": @(kPerPage).stringValue, @"page": @(page).stringValue}, ^(NSDictionary *response) {
        addMeanings(response, into);
        id next = response[@"next_page"];
        if ([next isKindOfClass:NSNumber.class] && page < kMostPages) fetchReferents(song, page + 1, into, done);
        else done(response != nil);   // a failed page is asked again next time
    });
}

#pragma mark - asking once per track

// Main queue only: every meaning Genius has for a track, by its id and names, empty for none.
static SGLRU<NSString *, NSArray<SGLyricsMeaning *> *> *sg_meanings;
static NSMutableDictionary<NSString *, NSMutableArray *> *sg_waiting;

static void answer(NSString *key, NSArray<SGLyricsMeaning *> *meanings, BOOL keep) {
    if (keep) [sg_meanings setObject:meanings forKey:key];
    NSArray *waiting = sg_waiting[key];
    [sg_waiting removeObjectForKey:key];
    for (void (^each)(NSArray<SGLyricsMeaning *> *) in waiting) each(meanings);
}

static void meaningsOf(NSString *trackID, void (^done)(NSArray<SGLyricsMeaning *> *meanings)) {
    if (!sg_meanings) {
        sg_meanings = [[SGLRU alloc] initWithLimit:kKeptTracks];
        sg_waiting = [NSMutableDictionary dictionary];
    }
    // Kept by the names too: Spotify can list a track under another version's until it plays (SGLyricsPlaying).
    SPTPlayerTrack *track = SGKaraokeTrackFor(trackID);
    NSString *title = track.trackTitle, *artist = track.artistName;
    // Not kept: the player may name the track later.
    if (!title.length || !artist.length) {
        done(@[]);
        return;
    }
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@", trackID, title, artist];
    NSArray<SGLyricsMeaning *> *known = [sg_meanings objectForKey:key];
    if (known) {
        done(known);
        return;
    }
    if (sg_waiting[key]) {
        [sg_waiting[key] addObject:[done copy]];
        return;
    }
    sg_waiting[key] = [NSMutableArray arrayWithObject:[done copy]];

    getJSON(SGGeniusSearchURL, SGGeniusSearchQuery(title, artist), ^(NSDictionary *response) {
        NSNumber *song = SGGeniusSongIn(response, title, artist);
        if (!song) {
            SGLog(@"meanings: no Genius song for %@ by %@", title, artist);
            answer(key, @[], response != nil);   // a failed search is asked again next time
            return;
        }
        NSMutableArray<SGLyricsMeaning *> *meanings = [NSMutableArray array];
        fetchReferents(song, 1, meanings, ^(BOOL complete) {
            SGLog(@"meanings: Genius song %@ for %@ has %lu annotations", song, title, (unsigned long)meanings.count);
            answer(key, meanings, complete);
        });
    });
}

// Each meaning goes to every line its fragment's first matchable line matches, so a chorus explained
// once is explained wherever it is sung.
static NSDictionary<NSNumber *, NSArray<SGLyricsMeaning *> *> *matched(NSArray<SGLyricsMeaning *> *meanings,
                                                                        NSArray<SGKaraokeLine *> *lines,
                                                                        SGLyricsMeaningsLevel level) {
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:lines.count];
    NSMutableArray<NSArray<NSString *> *> *words = [NSMutableArray arrayWithCapacity:lines.count];
    for (SGKaraokeLine *line in lines) {
        NSString *text = SGLyricsFoldedText(SGKaraokeLineText(line));
        [texts addObject:text];
        [words addObject:wordsOf(text)];
    }
    SGLyricsMeaningAuthor furthest = level == SGLyricsMeaningsArtist ? SGLyricsMeaningByArtist
                                   : level == SGLyricsMeaningsEditors ? SGLyricsMeaningByEditors : SGLyricsMeaningByCommunity;
    NSMutableDictionary<NSNumber *, NSMutableArray<SGLyricsMeaning *> *> *byLine = [NSMutableDictionary dictionary];
    for (SGLyricsMeaning *meaning in meanings) {
        if (meaning.author > furthest) continue;
        for (NSString *wanted in fragmentLines(meaning.fragment)) {
            NSArray<NSString *> *wantedWords = wordsOf(wanted);
            BOOL found = NO;
            for (NSUInteger i = 0; i < texts.count; i++) {
                if (!sameLine(wanted, wantedWords, texts[i], words[i])) continue;
                found = YES;
                NSMutableArray<SGLyricsMeaning *> *list = byLine[@(i)] ?: (byLine[@(i)] = [NSMutableArray array]);
                // A chorus annotated at each of its places carries the same words at every one.
                if (![[list valueForKey:@"body"] containsObject:meaning.body]) [list addObject:meaning];
            }
            if (found) break;
        }
    }
    for (NSMutableArray<SGLyricsMeaning *> *list in byLine.allValues) {
        [list sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(SGLyricsMeaning *a, SGLyricsMeaning *b) {
            return a.author < b.author ? NSOrderedAscending : a.author > b.author ? NSOrderedDescending : NSOrderedSame;
        }];
    }
    return byLine;
}

void SGLyricsMeaningsFor(NSString *trackID, NSArray<SGKaraokeLine *> *lines,
                         void (^done)(NSDictionary<NSNumber *, NSArray<SGLyricsMeaning *> *> *byLine)) {
    SGLyricsMeaningsLevel level = SGLyricsMeaningsShown();
    if (level == SGLyricsMeaningsOff || !trackID.length || !lines.count) return;
    meaningsOf(trackID, ^(NSArray<SGLyricsMeaning *> *meanings) {
        if (!meanings.count) {
            done(@{});
            return;
        }
        // Every annotation against every line, hundreds of each in a long song.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *byLine = matched(meanings, lines, level);
            SGLog(@"meanings: %lu of %lu lines of %@ explained", (unsigned long)byLine.count, (unsigned long)lines.count, trackID);
            dispatch_async(dispatch_get_main_queue(), ^{ done(byLine); });
        });
    });
}
