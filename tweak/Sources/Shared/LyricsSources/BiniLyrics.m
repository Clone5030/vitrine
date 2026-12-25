// BiniLyrics, the widest of the sources that serve Apple Music's own TTML: over a million recordings,
// word timed, and no key to ask for. Its API now redirects to lrc.red, which files each TTML under the
// recording's ISRC: with Spotify's ISRC for the track, that file is asked for first, the exact recording.
// Else, or when it has none, the search by title, artist and length, so it needs a source before it in
// the order — or the player — to have named the track. The search answers with metadata and a link; the
// TTML itself is a second request, to a plain file host.
#import "Core/SGCore.h"
#import "Shared/Haptics/Haptics.h"
#import "LyricsSources.h"

static NSString *const kAPI = @"https://lyrics-api.binimum.org/";
static NSString *const kByISRC = @"https://lrc.red/s/%@.ttml";
// A recording is only taken when its length is this close to the track's, so the words fall on the
// same beat. The search is by name, and a live or sped up cut of the same song is a different take.
static const NSInteger kLengthSlack = 4;

// The best of what the search found that is not named as another song: the title's own first, then word timing, then the
// closest length.
static NSDictionary *bestOf(id results, SGLyricsQuery *query) {
    NSInteger seconds = query.seconds;
    NSInteger (^lengthOf)(NSDictionary *) = ^NSInteger(NSDictionary *found) {
        id duration = found[@"duration"];
        return [duration respondsToSelector:@selector(integerValue)] ? [duration integerValue] : 0;
    };
    NSArray<NSDictionary *> *fitting = SGLyricsBestFirst([results isKindOfClass:NSArray.class] ? results : @[], SGLyricsFitUnread, ^SGLyricsFit(NSDictionary *found) {
        if (![found isKindOfClass:NSDictionary.class] || ![found[@"lyricsUrl"] isKindOfClass:NSString.class]) return SGLyricsFitNone;
        if (seconds > 0 && lengthOf(found) > 0 && labs(lengthOf(found) - seconds) > kLengthSlack) return SGLyricsFitNone;
        NSString *title = found[@"track_name"], *artist = found[@"artist_name"];
        return SGLyricsRecordFit([title isKindOfClass:NSString.class] ? @[title] : @[], [artist isKindOfClass:NSString.class] ? @[artist] : @[], query.title, query.artist);
    }, ^NSInteger(NSDictionary *found) {
        NSInteger off = seconds > 0 ? (lengthOf(found) > 0 ? labs(lengthOf(found) - seconds) : 1000) : 0;
        return [found[@"timing_type"] isEqual:@"word"] ? off : 10000 + off;
    });
    return fitting.firstObject;
}

// The result for a TTML, nil when it has no lines the page can show.
static SGLyricsResult *resultFor(NSString *ttml, BOOL wordTimed) {
    NSArray<SGKaraokeLine *> *lines = SGTTMLLines(ttml);
    if (!lines) return nil;
    SGLyricsResult *result = [SGLyricsResult new];
    result.synced = YES;
    result.wordTimed = wordTimed;
    result.karaokeLines = lines;
    NSArray<NSNumber *> *starts;
    NSArray<NSString *> *texts;
    SGLyricsPageLines(lines, &starts, &texts);
    result.starts = starts;
    result.texts = texts;
    return result;
}

static void search(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    if (!query.title.length || !query.artist.length) {
        SGLog(@"binilyrics: nothing to search with for %@", query.trackID);
        done(nil);
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *search = [NSMutableDictionary dictionaryWithDictionary:@{
        @"track": query.title,
        @"artist": query.artist,
    }];
    if (query.seconds > 0) search[@"duration"] = @(query.seconds).stringValue;
    if (query.album.length) search[@"album"] = query.album;
    SGLyricsGetJSON(SGLyricsURL(kAPI, search), nil, ^(id root) {
        NSDictionary *found = bestOf([root isKindOfClass:NSDictionary.class] ? root[@"results"] : nil, query);
        if (!found) {
            SGLog(@"binilyrics: nothing within %lds of %@", (long)kLengthSlack, SGLyricsLogName(query));
            done(nil);
            return;
        }
        SGLyricsGetTextThen([NSURL URLWithString:found[@"lyricsUrl"]], ^id(NSString *ttml) {
            return resultFor(ttml, [found[@"timing_type"] isEqual:@"word"]);
        }, ^(SGLyricsResult *result) {
            if (!result) SGLog(@"binilyrics: %@ gave nothing the page could show", found[@"lyricsUrl"]);
            else SGLog(@"binilyrics: %@ has %lu %@ lines", SGLyricsLogName(query),
                       (unsigned long)result.karaokeLines.count, result.wordTimed ? @"word timed" : @"line timed");
            done(result);
        });
    });
}

SGLyricsAsk SGBiniLyricsAsk = ^(SGLyricsQuery *query, void (^done)(SGLyricsResult *result)) {
    if (query.trackID.length != 22) {
        search(query, done);
        return;
    }
    // Asked once: the lyrics wait on it, and the search is there when Spotify does not answer.
    SGSpotifyISRC([@"spotify:track:" stringByAppendingString:query.trackID], 1, ^(NSString *isrc) {
        if (!isrc) {
            SGLyricsNoteRefusal(@"binilyrics");   // it was not asked for the file under the ISRC
            search(query, done);
            return;
        }
        SGLyricsGetTextThen([NSURL URLWithString:[NSString stringWithFormat:kByISRC, isrc]], ^id(NSString *ttml) {
            return resultFor(ttml, [ttml containsString:@"timing=\"Word\""]);
        }, ^(SGLyricsResult *result) {
            if (!result) {
                SGLog(@"binilyrics: nothing filed under %@, searched by name", isrc);
                search(query, done);
                return;
            }
            SGLog(@"binilyrics: %@ (%@) has %lu %@ lines", SGLogName(query.trackID, query.title ?: query.trackID), isrc,
                  (unsigned long)result.karaokeLines.count, result.wordTimed ? @"word timed" : @"line timed");
            done(result);
        });
    });
};
