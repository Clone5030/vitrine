// A source picked for one track (issue #67). The walk stops at the first source with timed lyrics, so a source
// lower in the order that has the song better timed is never asked; the redesigned player's ⋯ asks them all for
// the track playing, lists the ones with lines, and keeps the one picked as the track's lyrics.
//
// A pick keeps the source's answer as the track's, marked picked, and records what the track showed before it.
// A later walk uses the pick's saved lyrics, or asks it first: lines keep it, nothing drops it, a failed request leaves
// it and keeps the walk's answer unmarked. A pick made while a walk runs stands, and the walk's answer is recorded as the
// order's only when the walk ran the order as it is. Automatic puts the record back, or with the record gone
// has the lyrics asked for again as on a first play.
//
// Picks are kept on disk with their lyrics (LyricsCache.m), and a walk reads its track's from there. Only the user takes
// one back: a source switched off, or without the song for now, leaves the track on Automatic and the file where it is.
#import "Core/SGCore.h"
#import "LyricsSources.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Core/SGLRU.h"

NSNotificationName const SGLyricsSourceChosenNotification = @"spotifyglass.lyricsSourceChosen";
NSNotificationName const SGLyricsOffersDidChangeNotification = @"spotifyglass.lyricsOffersDidChange";

// Each track's asks are kept for the menu opened on it again; the picks are kept for the replays, and what
// Automatic puts back, which holds lines, for as many tracks as the walk keeps.
static const NSUInteger kAskedTracks = 10, kChosenTracks = 200, kAutomaticTracks = 40;

// Every source asked for one track, and who waits for them all.
@interface SGLyricsOfferAsk : NSObject
@property (nonatomic, copy) NSString *trackID;
// A result with lines, else NSNull. A source unasked for want of a name, or whose request may have failed, has
// none, and is asked again the next time the menu opens, as is one switched on since.
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *answers;
@property (nonatomic, strong) NSMutableSet<NSString *> *asking;
@property (nonatomic, strong) NSMutableSet<NSString *> *unanswered;   // could not say when last asked
@property (nonatomic, strong) NSMutableArray<void (^)(void)> *waiting;
@end

@implementation SGLyricsOfferAsk
@end

// What a track showed before its first pick, the order's choice, for Automatic to put back.
@interface SGLyricsAutomatic : NSObject
@property (nonatomic, strong) id kept;   // the walk's kept answer, as SGLyricsKeptAnswer reads it
@property (nonatomic, copy) NSString *credit;
@property (nonatomic, copy) NSArray<SGKaraokeLine *> *lines;
@end

@implementation SGLyricsAutomatic
@end

// Least recently used go first. An ask still waiting on a source stays; a pick that goes takes its Automatic with it.
static SGLRU<NSString *, SGLyricsOfferAsk *> *sg_asks;
static SGLRU<NSString *, NSString *> *sg_chosen;
static SGLRU<NSString *, SGLyricsAutomatic *> *sg_automatic;   // the last tracks in sg_chosen

NSString *SGLyricsChosenSource(NSString *trackID) {
    return trackID ? sg_chosen[trackID] : nil;
}

void SGLyricsTakeChoice(NSString *trackID, NSString *key) {
    if (!sg_chosen) {
        sg_chosen = [[SGLRU alloc] initWithLimit:kChosenTracks];
        sg_automatic = [[SGLRU alloc] initWithLimit:kAutomaticTracks];
        sg_chosen.evicted = ^(NSString *track, NSString *key) { [sg_automatic removeObjectForKey:track]; };
    }
    sg_chosen[trackID] = key;
}

// The user takes the pick back, or puts something else in its place.
void SGLyricsForgetChoice(NSString *trackID) {
    [sg_chosen removeObjectForKey:trackID];
    [sg_automatic removeObjectForKey:trackID];
    SGLyricsCacheDropPick(trackID);
}

static NSDictionary<NSString *, SGLyricsResult *> *offersIn(SGLyricsOfferAsk *ask) {
    NSMutableDictionary<NSString *, SGLyricsResult *> *offers = [NSMutableDictionary dictionary];
    [ask.answers enumerateKeysAndObjectsUsingBlock:^(NSString *key, id answer, BOOL *stop) {
        if (answer != NSNull.null) offers[key] = answer;
    }];
    return offers;
}

static void askMissing(SGLyricsOfferAsk *ask) {
    NSString *trackID = ask.trackID;
    NSMutableDictionary<NSString *, SGLyricsQuery *> *queries = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *key in SGLyricsOrder()) {
        if (ask.answers[key] || [ask.asking containsObject:key]) continue;
        // A query each, so what one source learns does not change what the next is asked.
        SGLyricsQuery *query = SGLyricsQueryFor(trackID);
        if (SGLyricsProviderFor(key).needsName && !(query.title.length && query.artist.length)) continue;
        queries[key] = query;
        [keys addObject:key];
    }
    if (!keys.count) return;
    SGLog(@"lyrics: asking %@ at once for %@, for the player's ⋯", [keys componentsJoinedByString:@", "], trackID);
    [ask.asking addObjectsFromArray:keys];
    for (NSString *key in keys) {
        SGLyricsProvider *provider = SGLyricsProviderFor(key);
        SGLyricsQuery *query = queries[key];
        NSUInteger failures = SGLyricsFailures(key), refusals = SGLyricsRefusals(key);
        provider.ask(query, ^(SGLyricsResult *result) {
            if (result.karaokeLines.count && !result.provider) result.provider = provider.name;
            // Nothing, while a request failed or was refused, is not "no lyrics".
            BOOL failed = !result.karaokeLines.count && (SGLyricsFailures(key) != failures || SGLyricsRefusals(key) != refusals);
            SGLog(@"lyrics: %@ offers %lu lines for %@%@", key, (unsigned long)result.karaokeLines.count, trackID,
                  failed ? @", a request failed or was refused; not kept" : @"");
            if (failed) [ask.unanswered addObject:key];
            else {
                [ask.unanswered removeObject:key];
                ask.answers[key] = result.karaokeLines.count ? result : NSNull.null;
            }
            [ask.asking removeObject:key];
            dispatch_async(dispatch_get_main_queue(), ^{
                // The list tells an answer with another song's words.
                SGLyricsPrepareWords(trackID, result, ^{ [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsOffersDidChangeNotification object:trackID]; });
            });
            if (ask.asking.count) return;
            NSArray *waiting = [ask.waiting copy];
            [ask.waiting removeAllObjects];
            for (void (^done)(void) in waiting) done();
        });
    }
}

static SGLyricsOfferAsk *askFor(NSString *trackID) {
    if (!sg_asks) {
        sg_asks = [[SGLRU alloc] initWithLimit:kAskedTracks];
        sg_asks.spare = ^BOOL(NSString *track, SGLyricsOfferAsk *ask) { return ask.asking.count > 0; };
    }
    SGLyricsOfferAsk *ask = sg_asks[trackID];
    if (!ask) {
        ask = [SGLyricsOfferAsk new];
        sg_asks[trackID] = ask;
        ask.trackID = trackID;
        ask.answers = [NSMutableDictionary dictionary];
        ask.asking = [NSMutableSet set];
        ask.unanswered = [NSMutableSet set];
        ask.waiting = [NSMutableArray array];
    }
    askMissing(ask);
    return ask;
}

void SGLyricsAskOffers(NSString *trackID) {
    askFor(trackID);
}

NSDictionary<NSString *, SGLyricsResult *> *SGLyricsOffersSoFar(NSString *trackID, NSArray<NSString *> **asking) {
    SGLyricsOfferAsk *ask = trackID ? sg_asks[trackID] : nil;
    if (asking) *asking = ask.asking.allObjects ?: @[];
    return ask ? offersIn(ask) : @{};
}

NSDictionary<NSString *, NSString *> *SGLyricsOffersUnanswered(NSString *trackID) {
    NSMutableDictionary<NSString *, NSString *> *reasons = [NSMutableDictionary dictionary];
    for (NSString *key in trackID ? sg_asks[trackID].unanswered : nil) {
        NSString *status = [key isEqualToString:SGSpicyLyricsKey] ? SGSpicyLyricsStatus() : nil;
        reasons[key] = status ? SGL(status) : SGL(@"Not answering right now");
    }
    return reasons;
}

void SGLyricsOffers(NSString *trackID, NSTimeInterval wait, void (^done)(NSDictionary<NSString *, SGLyricsResult *> *offers)) {
    SGLyricsOfferAsk *ask = askFor(trackID);
    __block BOOL called = NO;
    void (^once)(void) = ^{
        if (called) return;
        called = YES;
        done(offersIn(ask));
    };
    if (!ask.asking.count) {
        once();
        return;
    }
    [ask.waiting addObject:once];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), once);
}

void SGLyricsShow(NSString *trackID, NSString *credit, NSArray<SGKaraokeLine *> *lines) {
    // The credit before the lines, which the lyrics page asks for once it has them.
    SGLyricsSetCredit(trackID, credit);
    SGKaraokeKeepLines(trackID, lines);
    // Queued behind the keep above, so a page that drops its lines on this finds the new ones kept.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:trackID];
    });
}

void SGLyricsChooseSource(NSString *trackID, NSString *key) {
    id result = sg_asks[trackID].answers[key];
    if (![result isKindOfClass:SGLyricsResult.class]) return;
    SGLyricsResult *lyrics = result;
    BOOL first = !sg_chosen[trackID];
    SGLyricsTakeChoice(trackID, key);
    if (first) {
        SGLyricsAutomatic *automatic = [SGLyricsAutomatic new];
        automatic.kept = SGLyricsKeptAnswer(trackID);
        automatic.credit = SGLyricsCreditFor(trackID);
        automatic.lines = SGKaraokeLinesForTrack(trackID);
        sg_automatic[trackID] = automatic;
    }
    SGLog(@"lyrics: %@ picked for %@, %lu lines", key, trackID, (unsigned long)lyrics.karaokeLines.count);
    SGLyricsKeepChosen(trackID, lyrics);
    // The pick is saved below, but with its source switched off the file would still say that no source has the song.
    SGLyricsCacheDropNone(trackID);
    SGLyricsShow(trackID, lyrics.provider, lyrics.karaokeLines);
    SGLyricsQuery *query = SGLyricsQueryFor(trackID);
    SGLyricsResult *asked = [SGLyricsResult new];
    asked.title = query.title;
    asked.artist = query.artist;
    asked.seconds = query.seconds;
    SGLyricsCacheSavePick(trackID, key, lyrics, asked);
    SGLyricsFillWords(trackID, lyrics, query, nil);
}

void SGLyricsNoteOrderChoice(NSString *trackID, SGLyricsResult *lyrics) {
    SGLyricsAutomatic *automatic = sg_automatic[trackID];
    if (!automatic || automatic.kept) return;
    automatic.kept = lyrics;
    automatic.credit = lyrics.provider;
    automatic.lines = lyrics.karaokeLines;
}

void SGLyricsDropChoice(NSString *trackID, NSString *key) {
    if (!trackID || ![sg_chosen[trackID] isEqualToString:key]) return;
    SGLog(@"lyrics: %@ gave %@ nothing or is off, back to Automatic", key, trackID);
    [sg_chosen removeObjectForKey:trackID];
    [sg_automatic removeObjectForKey:trackID];
}

void SGLyricsChooseAutomatic(NSString *trackID) {
    if (!trackID) return;
    BOOL picked = sg_chosen[trackID] != nil;
    SGLyricsAutomatic *automatic = sg_automatic[trackID];
    SGLyricsForgetChoice(trackID);   // one that rests too, its source off or without the song
    if (!picked) return;
    // The order's answer when it was learned, else nothing, so the next request walks the order again.
    SGLyricsRestoreKept(trackID, automatic.kept);
    if (!automatic.lines) {
        // What the track showed is gone with its record, or was nothing while its walk ran: the lyrics are
        // asked for as on a first play, the order's answer weighed against Spotify's own where that is done.
        SGLog(@"lyrics: pick dropped for %@, asking again", trackID);
        SGKaraokeAskAgain(trackID);
        // The lyrics page drops the pick's lines on this and takes the answer as it comes.
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:trackID];
        return;
    }
    SGLog(@"lyrics: pick dropped for %@, back to %@, %lu lines", trackID, automatic.credit, (unsigned long)automatic.lines.count);
    SGLyricsShow(trackID, automatic.credit, automatic.lines);
    if (![automatic.kept isKindOfClass:SGLyricsResult.class]) return;
    SGLyricsFillWords(trackID, automatic.kept, SGLyricsQueryFor(trackID), nil);
    SGLyricsNoteSpotifyLines(trackID, nil, nil);   // Spotify's words may have come in while the pick stood
}

void SGLyricsForgetChoices(void) {
    for (NSString *trackID in sg_chosen.allKeys) {
        SGLyricsForgetChoice(trackID);
        SGLyricsRestoreKept(trackID, nil);
    }
    SGLyricsAskEverythingAgain();
}

void SGLyricsFetchAgain(NSString *trackID) {
    if (!trackID.length) return;
    SGLog(@"lyrics: %@ fetched again, everything kept for it forgotten", trackID);
    SGLyricsForgetChoice(trackID);
    [sg_asks removeObjectForKey:trackID];
    SGLyricsCacheDelete(trackID);
    SGLyricsRestoreKept(trackID, nil);
    SGMusixmatchForget(trackID);
    SGSpicyLyricsForget(trackID);
    SGAMLLForget(trackID);
    // A walk that is out saves what it finds after the delete. SGKaraokeAskAgain waits for one of its own, but others ask too.
    if (!SGKaraokeLooking(trackID)) SGLyricsStartOver(trackID);
    SGKaraokeAskAgain(trackID);
    [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:trackID];
}

static void askUnpickedAgain(void) {
    NSMutableSet<NSString *> *picked = [NSMutableSet set];
    SGLyricsEachKept(^(NSString *trackID, SGLyricsResult *result) { if (result.picked) [picked addObject:trackID]; });
    // A pick whose answer the walk has let go of since: its lines still show.
    for (NSString *trackID in sg_chosen.allKeys) if (!SGLyricsKeptAnswer(trackID)) [picked addObject:trackID];
    SGLog(@"lyrics: a setting changed, everything kept but %lu picks forgotten", (unsigned long)picked.count);
    [sg_automatic removeAllObjects];
    SGLyricsDropKept(picked);
    SGKaraokeAskAllAgain(picked);
    NSString *playing = SGKaraokePlayingTrack();
    if (playing && ![picked containsObject:playing]) {
        [NSNotificationCenter.defaultCenter postNotificationName:SGLyricsSourceChosenNotification object:playing];
    }
}

void SGLyricsAskEverythingAgain(void) {
    SGLyricsDropNone();
    askUnpickedAgain();
}

void SGLyricsWordTimingChanged(void) {
    if (SGLyricsEnabled()) askUnpickedAgain();   // Spotify's own lyrics are the same either way
}

void SGLyricsTranslationLanguageChanged(void) {
    [sg_asks removeAllObjects];
    SGSpicyLyricsForget(nil);
    askUnpickedAgain();
}
