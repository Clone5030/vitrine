// AMLL TTML DB (github.com/amll-dev/amll-ttml-db, CC0): a small volunteer collection of lyrics timed by the word,
// asked through its own API (amll.dev/en/reference/http-api) by Spotify's track id alone, so nothing but that id is
// sent and no name is needed. The TTML is read by SGTTML.m. Most tracks are not in it, so a miss is remembered.
#import "Core/SGCore.h"
#import "Core/SGLRU.h"
#import "LyricsSources.h"

static NSString *const kAPI = @"https://api.amll.dev/v1/lyrics/get";
// The files name no song length, and are timed against whichever release their maker had: lines that run this far
// past the track's end are another cut.
static const NSInteger kLengthSlack = 4;
// As long as the API lets its own 404 be cached.
static const NSTimeInterval kMissKept = 3600;

// When each track was last found missing. Main queue.
static SGLRU<NSString *, NSDate *> *misses(void) {
    static SGLRU<NSString *, NSDate *> *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ kept = [[SGLRU alloc] initWithLimit:200]; });
    return kept;
}

void SGAMLLForget(NSString *trackID) {
    [misses() removeObjectForKey:trackID];
}

// The reply as a result, nil when it holds no lines the page can show or they do not fit the track.
static SGLyricsResult *resultFor(id root, NSInteger seconds) {
    id data = [root isKindOfClass:NSDictionary.class] ? root[@"data"] : nil;
    NSArray<SGKaraokeLine *> *lines = SGTTMLLines([data isKindOfClass:NSDictionary.class] ? data[@"lyrics"] : nil);
    if (!lines) return nil;
    NSInteger end = [[lines valueForKeyPath:@"@max.end"] integerValue];
    if (seconds > 0 && end > (seconds + kLengthSlack) * 1000) {
        SGLog(@"amll: lines run to %lds, the track is %lds", (long)(end / 1000), (long)seconds);
        return nil;
    }
    SGLyricsResult *result = [SGLyricsResult new];
    result.synced = YES;
    result.wordTimed = SGKaraokeLinesTiming(lines) == SGKaraokeTimingWords;
    result.karaokeLines = lines;
    NSArray<NSNumber *> *starts;
    NSArray<NSString *> *texts;
    SGLyricsPageLines(lines, &starts, &texts);
    result.starts = starts;
    result.texts = texts;
    return result;
}

SGLyricsAsk SGAMLLAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    NSString *trackID = query.trackID;
    NSDate *missed = [misses() objectForKey:trackID];
    if (!SGLyricsIsSpotifyID(trackID) || (missed && -missed.timeIntervalSinceNow < kMissKept)) {
        done(nil);
        return;
    }
    NSInteger seconds = query.seconds;
    SGLyricsGetJSONReply(SGLyricsURL(kAPI, @{@"spotifyId": trackID}), nil, ^(id root, NSHTTPURLResponse *reply) {
        // The TTML is read off the main queue, as the other sources' is.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            SGLyricsResult *result = reply.statusCode == 200 ? resultFor(root, seconds) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                // Only an answer is kept as a miss: a request lost or refused is asked again.
                if (!result && (reply.statusCode == 404 || (reply.statusCode == 200 && root))) [misses() setObject:NSDate.date forKey:trackID];
                SGLog(@"amll: %@ %@", trackID, result ? [NSString stringWithFormat:@"has %lu lines", (unsigned long)result.karaokeLines.count]
                      : [NSString stringWithFormat:@"gave nothing (%ld)", (long)reply.statusCode]);
                done(result);
            });
        });
    });
};
