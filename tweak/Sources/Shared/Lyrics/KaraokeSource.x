// Where the karaoke page gets its lines and its clock. The color-lyrics body is copied as it passes
// the same URLSession delegates AdBlock/AdNetwork.x reads, untouched, and kept per track, since the
// page may open long after the request finished. The clock is SPTEsperantoPlayer's state, asked for on
// every frame: the player is caught the first time the app asks it, and its position runs on by itself.
// With a source of the mod's on, the color-lyrics body is Shared/LyricsSources' to answer and it
// hands the lines over.
#import <os/lock.h>
#import "Core/SGCore.h"
#import "Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/LockScreenLyrics/LockScreenLyrics.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Sing/Sing.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"
#import "Headers/SPTPlayer.h"
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import "Core/SGLRU.h"

static const NSUInteger kKeptTracks = 40;
static const NSUInteger kSeenTracks = 200;
// Seen tracks let go of together, so the metadata notes of every track are emptied once per batch, not per track.
static const NSUInteger kSeenSlack = 50;
// A track whose request was lost may be asked for again after this long, twice as long after each loss
// in a row up to the most: soon enough for the song still playing, not so soon that a busy server is pressed.
static const NSTimeInterval kRetryPause = 10, kRetryPauseMost = 60;
// The most when Spotify answered with nothing and a source could not say: each time asks every source again, and one
// that never answers would have a song without lyrics asked for all the while it plays.
static const NSTimeInterval kUnsurePauseMost = 600;
// A look that ended with nothing, and no way to ask Spotify, is not made again sooner than this: a reader that asks from
// inside SGKaraokeLinesKeptNotification would go on without end. Under the 5 s after which the readers look again.
static const CFTimeInterval kNothingPause = 4;
// What spclient needs from a request to answer it as the signed-in app.
static NSString *const kSpclientHeaders[] = {@"authorization", @"client-token", @"app-platform", @"spotify-app-version", @"user-agent", @"accept-language"};

static SGLRU<NSString *, NSArray<SGKaraokeLine *> *> *sg_lyrics;   // least recently used go first (setUp below)
static NSMutableSet<NSString *> *sg_requested;
// Of those, the ones with a request still out or waiting out its pause. A full cache spares their lines
// and leaves them asked for, so no second request runs beside the first.
static NSMutableSet<NSString *> *sg_asking;
static NSMutableDictionary<NSString *, NSNumber *> *sg_losses;   // requests lost in a row, by track
static NSMutableDictionary<NSString *, NSNumber *> *sg_pauses;   // the number of the pause each track waits out, by track
static NSMutableDictionary<NSString *, NSNumber *> *sg_nothingAt;   // when a look ended so (kNothingPause), by track
static NSMutableSet<NSString *> *sg_looking;   // asked of the sources or spclient right now (SGKaraokeLooking)
static NSMutableSet<NSString *> *sg_askAfter;  // of those, the ones SGKaraokeAskAgain asked again, once the look ends
static NSDictionary<NSString *, NSString *> *sg_spclientHeaders;
static NSMutableArray<void (^)(NSDictionary<NSString *, NSString *> *)> *sg_headersWaiting;   // SGSpclientHeaders
static __weak id sg_player;
// The music video playing and the song it is of (noteVideo). Main queue.
static NSString *sg_video, *sg_videoSong;
static NSArray<SGKaraokeLine *> *sg_videoOwn, *sg_videoFrom, *sg_videoLines;   // its lines, the song's, and what it shows
// Every track the player has reported, by id, so a source can name a track that is not the one
// playing at the moment it is asked: a lyrics request routinely lands a beat before the player
// moves on to its track. The last object seen is kept by pointer so the check on each call is free,
// and its id behind it, since the player hands out a fresh object with every state it reports.
static SGLRU<NSString *, SPTPlayerTrack *> *sg_seenTracks;
static SPTPlayerTrack *sg_lastSeen;
static NSString *sg_lastSeenID, *sg_lastSeenNames;
static BOOL sg_ownSources;   // a source of the mod's answers the color-lyrics request, not Spotify
static char kBodyKey;

static NSString *trackInURL(NSURL *url) {
    NSString *path = url.path;
    NSRange marker = [path rangeOfString:@"/color-lyrics/v2/track/"];
    if (marker.location == NSNotFound) return nil;
    NSString *track = [[path substringFromIndex:NSMaxRange(marker)] componentsSeparatedByString:@"/"].firstObject;
    return track.length ? track : nil;
}

// Read once per task: they are the session's and the request's, and the request no longer changes once its data
// comes in, while each chunk of it came through here.
static char kHeadersReadKey;
static void askForPlaying(void);
static BOOL linesShown(void);

static void rememberHeaders(NSURLSession *session, NSURLSessionTask *task) {
    if (objc_getAssociatedObject(task, &kHeadersReadKey)) return;
    objc_setAssociatedObject(task, &kHeadersReadKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSURLRequest *request = task.currentRequest;
    if (![request.URL.host containsString:@"spclient"]) return;
    NSDictionary *additional = session.configuration.HTTPAdditionalHeaders;
    NSString *auth = [request valueForHTTPHeaderField:@"authorization"] ?: additional[@"authorization"];
    if (!auth) {
        for (id key in additional) {
            if ([key isKindOfClass:NSString.class] && [key caseInsensitiveCompare:@"authorization"] == NSOrderedSame
                && [additional[key] isKindOfClass:NSString.class]) {
                auth = additional[key];
                break;
            }
        }
    }
    if (!auth) return;
    // Every spclient request comes here, and most carry the headers the last one did: check against `last`
    // directly before allocating a dictionary.
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static NSDictionary<NSString *, NSString *> *last;
    NSString *vals[sizeof(kSpclientHeaders) / sizeof(*kSpclientHeaders)];
    for (NSUInteger i = 0; i < sizeof(kSpclientHeaders) / sizeof(*kSpclientHeaders); i++) {
        NSString *name = kSpclientHeaders[i];
        NSString *val = [request valueForHTTPHeaderField:name];
        if (!val && additional.count) {
            id raw = additional[name];
            if ([raw isKindOfClass:NSString.class]) val = raw;
            else {
                for (id key in additional) {
                    if ([key isKindOfClass:NSString.class] && [key caseInsensitiveCompare:name] == NSOrderedSame
                        && [additional[key] isKindOfClass:NSString.class]) {
                        val = additional[key];
                        break;
                    }
                }
            }
        }
        vals[i] = val;
    }
    os_unfair_lock_lock(&lock);
    BOOL same = last != nil;
    if (same) {
        for (NSUInteger i = 0; i < sizeof(kSpclientHeaders) / sizeof(*kSpclientHeaders); i++) {
            NSString *prev = last[kSpclientHeaders[i]];
            if (vals[i] != prev && ![vals[i] isEqualToString:prev]) { same = NO; break; }
        }
    }
    if (same) {
        os_unfair_lock_unlock(&lock);
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < sizeof(kSpclientHeaders) / sizeof(*kSpclientHeaders); i++) {
        if (vals[i]) headers[kSpclientHeaders[i]] = vals[i];
    }
    NSDictionary<NSString *, NSString *> *fresh = [headers copy];
    last = fresh;
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL first = !sg_spclientHeaders;
        sg_spclientHeaders = fresh;
        NSArray *waiting = sg_headersWaiting;
        sg_headersWaiting = nil;
        for (void (^waiter)(NSDictionary<NSString *, NSString *> *) in waiting) waiter(fresh);
        // A look made before this had nothing to ask Spotify with, and the readers ask again only slowly.
        if (first) askForPlaying();
    });
    os_unfair_lock_unlock(&lock);
}

void SGSpclientHeaders(void (^use)(NSDictionary<NSString *, NSString *> *headers)) {
    if (sg_spclientHeaders) {
        use(sg_spclientHeaders);
        return;
    }
    if (!sg_headersWaiting) sg_headersWaiting = [NSMutableArray array];
    [sg_headersWaiting addObject:[use copy]];
}

static SPTPlayerState *playerState(void);
static NSString *idOf(SPTPlayerTrack *track);

static SPTPlayerTrack *upNextIn(SPTPlayerState *state) {
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    id next = [future isKindOfClass:NSArray.class] ? [(NSArray *)future firstObject] : nil;
    return [next isKindOfClass:objc_getClass("SPTPlayerTrack")] ? next : nil;
}

// Lines with no translation of their own take Musixmatch's community ones in the Lyrics page's language,
// whichever source they came from, Spotify's own included, matched by their text. Only the redesign shows
// translations, so the native look asks for none. The translated lines are copies kept in place of the
// lines: the lyrics view measures lines off the main thread, and a new array is what tells it to look.
// Musixmatch answers at once once it has answered, so lines kept again take the translations straight away.
static void translate(NSString *track) {
    NSString *language = SGRedesignedUI() ? SGLyricsTranslationLanguage() : nil;
    if (!language || SGKaraokeHasTranslations(sg_lyrics[track])) return;
    SGMusixmatchTranslations(track, language, ^(NSDictionary<NSString *, NSString *> *byLine) {
        // Whatever is kept by now, which may be Spotify's timed lines in place of the plain ones asked for.
        NSArray<SGKaraokeLine *> *kept = sg_lyrics[track];
        if (!byLine || SGKaraokeHasTranslations(kept)) return;
        NSArray<SGKaraokeLine *> *translated = SGMusixmatchTranslatedLines(kept, byLine);
        if (translated) sg_lyrics[track] = translated;
    });
}

NSNotificationName const SGKaraokeLinesKeptNotification = @"spotifyglass.karaoke.linesKept";

// Main queue only. At each look's end (and at each keep): a track asked again while its look was out is asked
// again now, though not from inside the look's end, which still has its answer to put away and may ask Spotify next.
static void announce(NSString *track) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:track];
    if ([track isEqualToString:sg_videoSong]) [NSNotificationCenter.defaultCenter postNotificationName:SGKaraokeLinesKeptNotification object:sg_video];
    if (!track || ![sg_askAfter containsObject:track]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Left noted while a look is out again (Spotify asked next for timing): its end announces once more.
        if (![sg_askAfter containsObject:track] || SGKaraokeLooking(track)) return;
        // Taken off first: SGKaraokeAskAgain announces too.
        [sg_askAfter removeObject:track];
        // The look that ended kept its answer with the sources, which the fresh ask must not get back.
        SGLyricsRestoreKept(track, nil);
        SGLyricsCacheDropNone(track);
        SGKaraokeAskAgain(track);
    });
}

BOOL SGKaraokeLooking(NSString *trackID) {
    return trackID && ([sg_looking containsObject:trackID] || ([trackID isEqualToString:sg_video] && [sg_looking containsObject:sg_videoSong]));
}

// Main queue only. Past kKeptTracks the track used least recently goes, but never the track playing, the one up
// next or one still being asked for (sg_lyrics.spare); what goes is no longer requested, so it can be asked for again.
static void keep(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    sg_lyrics[track] = SGKaraokeInTimeOrder(lines);
    if (lines.count) translate(track);
    announce(track);
}

void SGKaraokeKeepLines(NSString *track, NSArray<SGKaraokeLine *> *lines) {
    dispatch_async(dispatch_get_main_queue(), ^{ keep(track, lines); });
}

void SGKaraokeTakeWords(NSString *track, NSArray<SGKaraokeLine *> *from, NSArray<SGKaraokeLine *> *to) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray<SGKaraokeLine *> *taken = SGKaraokeLinesTakingWords(sg_lyrics[track], from, to);
        if (!taken) return;
        sg_lyrics[track] = taken;
        translate(track);
        announce(track);
    });
}

static void received(NSURLSession *session, NSURLSessionTask *task, NSData *data) {
    rememberHeaders(session, task);
    if (sg_ownSources || !trackInURL(task.currentRequest.URL)) return;
    NSMutableData *body = objc_getAssociatedObject(task, &kBodyKey);
    if (!body) objc_setAssociatedObject(task, &kBodyKey, (body = [NSMutableData data]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [body appendData:data];
}

static void completed(NSURLSessionTask *task, NSError *error) {
    NSMutableData *body = objc_getAssociatedObject(task, &kBodyKey);
    if (!body) {
        NSString *path = task.currentRequest.URL.path;
        if (!sg_ownSources && path && [path rangeOfString:@"lyrics" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            SGLog(@"karaoke: lyrics request not read: %@ (error %@)", path, SGErrorCode(error));
        }
        return;
    }
    objc_setAssociatedObject(task, &kBodyKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *track = trackInURL(task.currentRequest.URL);
    if (error || !track) return;
    NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesFromBody(body);
    SGLog(@"karaoke: lyrics for %@, %lu bytes, %lu synced lines", track, (unsigned long)body.length, (unsigned long)lines.count);
    if (lines) SGKaraokeKeepLines(track, lines);
}

static NSInteger lengthOf(NSString *trackID) {
    return [SGKaraokeTrackFor(trackID).metadata[@"duration"] integerValue];
}

// Its own lines, but for the song's when it has none, or none with times where the song's times fit. The same array until
// one of the two changes: a new one is what tells the lyrics view to look.
static NSArray<SGKaraokeLine *> *videoLines(void) {
    NSArray<SGKaraokeLine *> *own = sg_lyrics[sg_video], *song = sg_lyrics[sg_videoSong];
    if (own != sg_videoOwn || song != sg_videoFrom) {
        sg_videoOwn = own;
        sg_videoFrom = song;
        sg_videoLines = SGKaraokeVideoKeepsTimes(lengthOf(sg_video), lengthOf(sg_videoSong)) ? song : SGKaraokeLinesUntimed(song);
        if (own && (!sg_videoLines || SGKaraokeLinesTiming(own) != SGKaraokeTimingNone || SGKaraokeLinesTiming(sg_videoLines) == SGKaraokeTimingNone)) sg_videoLines = own;
        else if (song) SGLog(@"karaoke: the video %@ has %lu lines of its song %@, %@", sg_video, (unsigned long)sg_videoLines.count, sg_videoSong,
                        sg_videoLines == song ? @"with their times" : @"without times");
    }
    return sg_videoLines;
}

NSArray<SGKaraokeLine *> *SGKaraokeLinesForTrack(NSString *trackID) {
    if (!trackID) return nil;
    return [trackID isEqualToString:sg_video] ? videoLines() : sg_lyrics[trackID];
}

NSString *SGKaraokeLinesTrack(NSString *trackID) {
    if (![trackID isEqualToString:sg_video]) return trackID;
    NSArray<SGKaraokeLine *> *lines = videoLines();
    return lines && lines != sg_videoOwn ? sg_videoSong : trackID;
}

// Main queue only. The track stays asked for through the pause, so the readers asking on every tick
// send nothing until it is over. One asked for again meanwhile has a new request out, which this pause leaves alone.
static void askAgainLater(NSString *trackID, NSTimeInterval most) {
    NSUInteger losses = sg_losses[trackID].unsignedIntegerValue;
    sg_losses[trackID] = @(losses + 1);
    NSTimeInterval pause = MIN(kRetryPause * pow(2, losses), most);
    SGLog(@"karaoke: lyrics for %@ not answered, may ask again in %.0fs", trackID, pause);
    static NSUInteger number;
    NSNumber *own = sg_pauses[trackID] = @(++number);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(pause * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![sg_pauses[trackID] isEqual:own]) return;
        [sg_pauses removeObjectForKey:trackID];
        [sg_asking removeObject:trackID];
        [sg_requested removeObject:trackID];
    });
}

// Whether a loaded image has this file name; EeveeSpotify's Reincarnated fork also loads EeveeSwiftProtobuf.
static BOOL imageLoaded(const char *wanted) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *image = _dyld_get_image_name(i);
        const char *name = image ? strrchr(image, '/') : NULL;
        if (name && strcasecmp(name + 1, wanted) == 0) return YES;
    }
    return NO;
}

// A jailbreak keeps its tweaks in /usr/lib/TweakInject.
static BOOL fromApple(const char *image) {
    return strstr(image, "/System/Library/") || (strstr(image, "/usr/lib/") && !strstr(image, "/TweakInject/"));
}

// Only loaded code counts, never a file's name: an IPA can keep EeveeSpotify's icons
// (EeveeSpotifyAnime@2x.png) after its dylib is gone. EeveeSpotify ships as EeveeSpotify.dylib, but an
// IPA builder can rename it (EeveeSpotify-6.6.dylib) or wrap it as EeveeSpotify.framework, so its Swift
// settings page, which every fork keeps under the module EeveeSpotify, counts as well. It may load after
// the mod, so a NO is asked again, though only once more images have loaded, and a YES is kept.
BOOL SGEeveeSpotifyInjected(void) {
    static BOOL found;
    static uint32_t looked;
    uint32_t images = _dyld_image_count();
    if (found || images == looked) return found;
    looked = images;
    // Apple's libraries go on loading all through a launch, and asking for a class that is not there takes 2 to 3 ms.
    static uint32_t lookedOthers;
    uint32_t others = 0;
    for (uint32_t i = 0; i < images; i++) {
        const char *image = _dyld_get_image_name(i);
        if (image && !fromApple(image)) others++;
    }
    if (others == lookedOthers) return NO;
    lookedOthers = others;
    if (imageLoaded("EeveeSpotify.dylib") || objc_getClass("_TtC12EeveeSpotify27EeveeSettingsViewController")) {
        found = YES;
        SGLog(@"lyrics: EeveeSpotify is injected");
    }
    return found;
}

// Whether EeveeSpotify answers Spotify's lyrics, read from its own settings in the standard defaults.
// It decides at launch and asks for a restart to change, so the first answer is kept. Anything not
// known to turn its lyrics off counts as on, a missing key and an unknown version included.
static BOOL eeveeLyricsOn(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        id source = [defaults objectForKey:@"lyricsSource"];      // 4 is "Do not replace lyrics"
        id patch = [defaults objectForKey:@"patchType"];          // Reincarnated: 0 not set, 1 off, 2 on
        BOOL sourceOff = [source isKindOfClass:NSNumber.class] && [source integerValue] == 4;
        BOOL unpatched = imageLoaded("EeveeSwiftProtobuf") && [patch isKindOfClass:NSNumber.class]
                      && ([patch integerValue] == 0 || [patch integerValue] == 1);
        on = !(getenv("EEVEE_DISABLE_ALL") || sourceOff || unpatched);
        SGLog(@"lyrics: EeveeSpotify's lyrics are %@ (lyricsSource %@, patchType %@)", on ? @"on" : @"off", source, patch);
    });
    return on;
}

BOOL SGLyricsStandAsideForEevee(void) {
    return SGEeveeSpotifyInjected() && eeveeLyricsOn() && !SGHidden(SGKeyLyricsBesideEevee);
}

BOOL SGEeveeLyricsOn(void) {
    return SGEeveeSpotifyInjected() && eeveeLyricsOn();
}

// Main queue only. NO, asking nothing, before any request of Spotify's has shown the headers, and with
// EeveeSpotify injected, whose lyrics answer the request: a second asker beside it froze Spotify after launch.
static BOOL requestFromSpotify(NSString *trackID) {
    NSDictionary<NSString *, NSString *> *headers = sg_spclientHeaders;
    if (!headers || SGLyricsStandAsideForEevee()) return NO;
    [sg_requested addObject:trackID];
    [sg_asking addObject:trackID];
    [sg_looking addObject:trackID];
    NSString *address = [NSString stringWithFormat:@"https://spclient.wg.spotify.com/color-lyrics/v2/track/%@?format=json&vocalRemoval=false&market=from_token", trackID];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [request setValue:value forHTTPHeaderField:name];
    }];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    // The mod's own, so LyricsHook's request hook does not send it to the donor.
    [NSURLProtocol setProperty:@YES forKey:SGLyricsOwnRequestKey inRequest:request];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *body, NSURLResponse *response, NSError *error) {
        NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesFromBody(body);
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        SGLog(@"karaoke: fetched lyrics for %@: status %ld, %lu lines (%@), error %@", trackID,
              (long)status, (unsigned long)lines.count,
              SGKaraokeLinesTiming(lines) == SGKaraokeTimingNone ? @"untimed" : @"line timed", SGErrorCode(error));
        // A refused authorization is lost too: the captured one may have expired, and Spotify's next
        // spclient request brings a fresh one.
        BOOL lost = SGLyricsReplyFailed(response, error) || status == 401 || status == 403;
        dispatch_async(dispatch_get_main_queue(), ^{
            [sg_looking removeObject:trackID];
            if (sg_ownSources) SGLyricsNoteSpotifyLines(trackID, lines, nil);
            // The sources' answer is kept when all of them could say, "none" as well. Without it nothing is certain, and
            // left asked for the track would show no lyrics until Spotify was restarted.
            BOOL unsure = sg_ownSources && !lines && !sg_lyrics[trackID] && !SGLyricsKeptAnswer(trackID);
            if (lost || unsure) {
                askAgainLater(trackID, lost ? kRetryPauseMost : kUnsurePauseMost);
            } else {
                [sg_asking removeObject:trackID];
                [sg_losses removeObjectForKey:trackID];
                // Asked after the chain found plain text only: Spotify's replace it only when they are timed,
                // and never a source picked for the track from the player's ⋯ that answered.
                NSArray<SGKaraokeLine *> *kept = sg_lyrics[trackID];
                id answer = SGLyricsKeptAnswer(trackID);
                BOOL picked = [answer isKindOfClass:SGLyricsResult.class] && [(SGLyricsResult *)answer picked];
                if (lines && !picked && !(kept && SGKaraokeLinesTiming(kept) <= SGKaraokeLinesTiming(lines))) {
                    keep(trackID, lines);
                    SGLyricsSetCredit(trackID, @"Spotify");
                    return;
                }
            }
            announce(trackID);
        });
    }] resume];
    return YES;
}

// Main queue only. The track's lines are forgotten, and the track playing is asked for again as on a first play.
// A look still out would put its answer away after that, so the track is noted and asked again as it ends (announce).
void SGKaraokeAskAgain(NSString *trackID) {
    if (!trackID) return;
    if ([sg_looking containsObject:trackID]) {
        [sg_askAfter addObject:trackID];
        return;
    }
    [sg_nothingAt removeObjectForKey:trackID];
    [sg_lyrics removeObjectForKey:trackID];
    [sg_requested removeObject:trackID];
    [sg_asking removeObject:trackID];
    [sg_losses removeObjectForKey:trackID];
    [sg_pauses removeObjectForKey:trackID];
    if ([trackID isEqualToString:SGKaraokePlayingTrack()] || [trackID isEqualToString:sg_videoSong]) SGKaraokeRequestLyrics(trackID);
    announce(trackID);
}

void SGKaraokeAskAllAgain(NSSet<NSString *> *but) {
    // EeveeSpotify's answers to Spotify's own requests cannot be asked for from here, so their lines stay.
    if (SGLyricsStandAsideForEevee()) return;
    for (NSString *trackID in [sg_requested setByAddingObjectsFromArray:sg_lyrics.allKeys]) {
        // A track that had none stays asked for while the sources' "no lyrics" stands.
        if (!sg_lyrics[trackID] && SGLyricsKeptAnswer(trackID) && ![sg_looking containsObject:trackID]) continue;
        // A walk under way has just been started over (SGLyricsDropKept), and its answer comes here by itself.
        if ([but containsObject:trackID] || ([sg_looking containsObject:trackID] && SGLyricsFetching(trackID))) continue;
        SGKaraokeAskAgain(trackID);
    }
}

void SGKaraokeAskSpotifyForTiming(NSString *trackID) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!trackID || [sg_requested containsObject:trackID]) return;
        requestFromSpotify(trackID);
    });
}

// A local file the sources had nothing for is asked again this many times, on askAgainLater's pauses:
// nothing may mean a request was lost, and LRCLIB asked alone cannot say which it was, so a song it has
// nothing for is not asked for every minute while it plays. ponytail: an outage longer than the pauses
// (about two minutes) leaves the file without lyrics until its names are edited or Spotify restarts; a
// source answer that tells "lost" from "none" would lift that.
static const NSUInteger kLocalTries = 4;

// With no source of the mod's switched on, a local file still gets LRCLIB, the open and keyless floor of
// the order, by the names it goes by: spclient has nothing for it, and without this the redesign's
// lyrics, the lock screen and the Live Activity would have nothing to show. Answers NO, asking nothing,
// when the file has no title and artist to search with.
static BOOL askLrcLib(NSString *trackID, void (^done)(SGLyricsResult *lyrics)) {
    NSDictionary *info = SGLocalFileInfo(trackID);
    SGLyricsProvider *lrclib = SGLyricsProviderFor(@"lrclib");
    if (!lrclib.ask || ![info[@"title"] length] || ![info[@"artist"] length]) return NO;
    SGLyricsQuery *query = [SGLyricsQuery new];
    query.trackID = trackID;
    query.title = info[@"title"];
    query.artist = info[@"artist"];
    query.album = info[@"album"];
    query.seconds = [info[@"seconds"] integerValue];
    SGLog(@"karaoke: no source is on, asking LRCLIB for the local file");
    lrclib.ask(query, ^(SGLyricsResult *lyrics) {
        if (lyrics.karaokeLines && !lyrics.provider) lyrics.provider = lrclib.name;
        done(lyrics);
    });
    return YES;
}

// Main queue only. The sources' look is over: Spotify is asked next, so the look goes on, or with nothing to ask it with
// it ends here.
static void askSpotifyNext(NSString *trackID) {
    if (requestFromSpotify(trackID)) return;
    sg_nothingAt[trackID] = @(CACurrentMediaTime());
    announce(trackID);
}

// Main queue only.
void SGKaraokeRequestLyrics(NSString *trackID) {
    if ([trackID isEqualToString:sg_video]) SGKaraokeRequestLyrics(sg_videoSong);
    if (!trackID || sg_lyrics[trackID] || [sg_requested containsObject:trackID]) return;
    NSNumber *nothingAt = sg_nothingAt[trackID];
    if (nothingAt && CACurrentMediaTime() - nothingAt.doubleValue < kNothingPause) return;
    // spclient has nothing for a local file, which only the sources can name. A file of the user's own,
    // linked to it or matching its names, comes before every source.
    BOOL local = SGLocalFileIs(trackID);
    SGLyricsResult *imported = local ? SGImportedLRCFor(trackID, nil, nil) : nil;
    if (imported) {
        keep(trackID, imported.karaokeLines);
        SGLyricsSetCredit(trackID, imported.provider);
        return;
    }
    if (!sg_ownSources && !local) {
        requestFromSpotify(trackID);
        return;
    }
    [sg_requested addObject:trackID];
    [sg_asking addObject:trackID];
    [sg_looking addObject:trackID];
    void (^answered)(SGLyricsResult *) = ^(SGLyricsResult *lyrics) {
        // Spotify's own timed lines may have been kept meanwhile (LyricsHook.x does not have them wait for a slow
        // source). They stand over plain text or nothing, and there is nothing more to ask Spotify for.
        if (!lyrics.picked && SGKaraokeLinesTiming(sg_lyrics[trackID]) < SGKaraokeLinesTiming(lyrics.karaokeLines)) {
            [sg_looking removeObject:trackID];
            [sg_asking removeObject:trackID];
            [sg_losses removeObjectForKey:trackID];
            announce(trackID);
            return;
        }
        // The look is over here, except while Pixie's saved lines are read below: the track stays in sg_looking
        // until their callback runs, so SGKaraokeAskAgain waits for them.
        if (lyrics.karaokeLines || local) [sg_looking removeObject:trackID];
        if (lyrics.karaokeLines) {
            [sg_asking removeObject:trackID];
            [sg_losses removeObjectForKey:trackID];
            keep(trackID, lyrics.karaokeLines);   // on the main queue, where the sources answer
            SGLyricsSetCredit(trackID, lyrics.provider);
            // Plain text is shown while Spotify is asked whether it has the song timed; it has no local file.
            if (local || SGKaraokeLinesTiming(lyrics.karaokeLines) != SGKaraokeTimingNone) return;
        } else if (local) {
            // Asked again after a pause; a miss the sources keep answers at once then. An instrumental, or
            // a file out of tries, is left asked for: the readers ask on every tick, and an edit of its
            // names gives it a new key.
            if (!lyrics.instrumental && sg_losses[trackID].unsignedIntegerValue < kLocalTries) askAgainLater(trackID, kRetryPauseMost);
            else [sg_asking removeObject:trackID];
            announce(trackID);
            return;
        }
        // No source answered, as offline: a song Pixie downloaded has the lines saved for it, kept and credited as a
        // source's answer is. Then Spotify is asked as below (for timing, when the saved lines have none).
        if (!lyrics.karaokeLines && SGPixieSavedLines(trackID, ^(NSArray<SGKaraokeLine *> *saved, NSString *provider) {
                [sg_looking removeObject:trackID];
                BOOL kept = saved.count && !sg_lyrics[trackID];
                if (kept) {
                    keep(trackID, saved);
                    SGLyricsSetCredit(trackID, provider);
                }
                [sg_asking removeObject:trackID];
                [sg_requested removeObject:trackID];
                if (saved.count && SGKaraokeLinesTiming(saved) != SGKaraokeTimingNone) {
                    // The look ends here; keep announced it, else it is announced now (a re-ask noted meanwhile).
                    if (!kept) announce(trackID);
                    return;
                }
                askSpotifyNext(trackID);
            })) return;
        [sg_looking removeObject:trackID];
        [sg_asking removeObject:trackID];
        [sg_requested removeObject:trackID];
        askSpotifyNext(trackID);
    };
    if (sg_ownSources) {
        SGLyricsFetch(trackID, answered);
    } else if (!askLrcLib(trackID, answered)) {
        [sg_asking removeObject:trackID];
        [sg_looking removeObject:trackID];
        announce(trackID);
    }
}

id SGKaraokePlayer(void) {
    return sg_player;
}

static SPTPlayerState *playerState(void) {
    id player = sg_player;
    return [player respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)player state] : nil;
}

// Neither names a song while the DJ speaks in its place (PlayerVoice.h).
NSString *SGKaraokePlayingTrack(void) {
    return SGPlayerVoice() ? nil : idOf(playerState().track);
}

NSString *SGKaraokeTrackIn(SPTPlayerState *state) {
    return SGPlayerVoice() ? nil : idOf(state.track);
}

NSInteger SGKaraokePositionMs(void) {
    SPTPlayerState *state = playerState();
    if (!state) return -1;
    return (NSInteger)((state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000);
}

// One song's offset is kept for the track playing, so the page's per-frame read is a string compare, not a
// defaults read. It is refreshed when the track changes and set by SGLyricsSetTrackOffsetMs before its write, since
// observers of the defaults compare SGKaraokeDelayMs() as the write posts.
static const NSUInteger kOffsetTracks = 300;
static os_unfair_lock sg_offsetLock = OS_UNFAIR_LOCK_INIT;
static NSString *sg_offsetTrack;
static NSInteger sg_offsetMs;

static NSInteger storedOffset(NSString *trackID) {
    id ms = [NSUserDefaults.standardUserDefaults dictionaryForKey:SGKeyLyricsTrackOffsets][trackID];
    return [ms isKindOfClass:NSNumber.class] ? [ms integerValue] : 0;
}

NSInteger SGLyricsTrackOffsetMs(NSString *trackID) {
    if (!trackID) return 0;
    os_unfair_lock_lock(&sg_offsetLock);
    if (![trackID isEqualToString:sg_offsetTrack]) {
        sg_offsetTrack = trackID;
        sg_offsetMs = storedOffset(trackID);
    }
    NSInteger ms = sg_offsetMs;
    os_unfair_lock_unlock(&sg_offsetLock);
    return ms;
}

void SGLyricsSetTrackOffsetMs(NSString *trackID, NSInteger ms) {
    ms = MAX(-SGLyricsTrackOffsetLimitMs, MIN(SGLyricsTrackOffsetLimitMs, ms));
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *offsets = [[defaults dictionaryForKey:SGKeyLyricsTrackOffsets] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *order = [[defaults arrayForKey:SGKeyLyricsTrackOffsetOrder] mutableCopy] ?: [NSMutableArray array];
    [order removeObject:trackID];
    if (ms) {
        offsets[trackID] = @(ms);
        [order addObject:trackID];
        while (order.count > kOffsetTracks) {
            [offsets removeObjectForKey:order.firstObject];
            [order removeObjectAtIndex:0];
        }
    } else {
        [offsets removeObjectForKey:trackID];
    }
    [defaults setObject:order forKey:SGKeyLyricsTrackOffsetOrder];
    os_unfair_lock_lock(&sg_offsetLock);
    sg_offsetTrack = trackID;
    sg_offsetMs = ms;
    os_unfair_lock_unlock(&sg_offsetLock);
    [defaults setObject:offsets forKey:SGKeyLyricsTrackOffsets];
    SGLyricsDelayMoved();
}

NSInteger SGKaraokeDelayMs(void) {
    return SGLyricsDelayMs() + SGLyricsTrackOffsetMs(SGKaraokePlayingTrack());
}

void SGKaraokeSeek(NSInteger ms) {
    // A song's own offset can be negative, and a first line's start plus it below 0.
    ms = MAX(0, ms);
    // Karaoke seeks too when nothing reads the lyrics, and then no player was caught here (the %ctor).
    id player = sg_player ?: SGPlayer();
    if (![player respondsToSelector:@selector(seekTo:)]) {
        SGLog(@"seek: to %ld ms, but no player to seek", (long)ms);
        return;
    }
    // Where it was and where it is half a second on, with Karaoke's lead and the correction it takes off, so the log
    // says whether a seek lands where it was sent.
    SPTPlayerState *state = playerState();
    NSInteger before = SGKaraokePositionMs();
    NSString *lead = [NSString stringWithFormat:@"Karaoke holds %.2f s, takes %.2f s off", SGSingHeldLead(), state ? SGSingLeadOf(state) : 0];
    [(id<SPTPlayer>)player seekTo:ms / 1000.0];
    SGLog(@"seek: to %ld ms (sent %.3f s to %@) from %ld ms; %@", (long)ms, ms / 1000.0, [player class], (long)before, lead);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SPTPlayerState *now = playerState();
        SGLog(@"seek: half a second after the seek to %ld ms the position reads %ld ms (%ld ms off); Karaoke holds %.2f s, takes %.2f s off", (long)ms,
              (long)SGKaraokePositionMs(), (long)(SGKaraokePositionMs() - ms - 500), SGSingHeldLead(), now ? SGSingLeadOf(now) : 0);
    });
}

// A Spotify track by its base62 id, a local file by its URI (Shared/LocalFiles/LocalFiles.h).
// The id is kept on the track, which the page asks for on every frame; a local file's key is not,
// as a rename changes it.
static char sg_trackIDKey;
static NSString *idOf(SPTPlayerTrack *track) {
    NSString *kept = track ? objc_getAssociatedObject(track, &sg_trackIDKey) : nil;
    if (kept) return kept;
    id uri = track.URI;
    NSString *text = [uri isKindOfClass:NSURL.class] ? ((NSURL *)uri).absoluteString : [uri description];
    if (![text hasPrefix:@"spotify:track:"]) return SGLocalFileLyricsKey(text);
    NSString *trackID = [text substringFromIndex:@"spotify:track:".length];
    objc_setAssociatedObject(track, &sg_trackIDKey, trackID, OBJC_ASSOCIATION_RETAIN);
    return trackID;
}

// Tracks come in from the player and from every list that reads their metadata. Past kSeenTracks the ones seen least
// recently go, kSeenSlack at a time; the track playing stays (SGLRUSetPlaying in seen()), since seen()
// remembers it only when it changes.
static void remember(SPTPlayerTrack *track, NSString *trackID) {
    @synchronized (sg_seenTracks) { sg_seenTracks[trackID] = track; }
}

SPTPlayerTrack *SGKaraokeTrackFor(NSString *trackID) {
    if (!trackID) return nil;
    @synchronized (sg_seenTracks) { return sg_seenTracks[trackID]; }
}

void SGKaraokeRememberTrack(SPTPlayerTrack *track, NSString *trackID) {
    if (!sg_seenTracks || !trackID) return;
    // The track playing goes by the names the player gave it (seen): a list can hold it under another version's.
    @synchronized (sg_seenTracks) {
        if ([trackID isEqualToString:sg_lastSeenID] && sg_seenTracks[trackID]) return;
    }
    remember(track, trackID);
}

// The song up next is asked for once the one playing has played for this long and its own search is over, so skipping through
// songs asks for none of their followers.
static const NSTimeInterval kNextWait = 3;

static void prefetchNext(NSString *playing) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static NSUInteger newest;
        NSUInteger number = ++newest;
        void (^ask)(SGLyricsResult *) = ^(SGLyricsResult *result) {
            if (number != newest || NSProcessInfo.processInfo.lowPowerModeEnabled) return;
            SPTPlayerState *state = playerState();
            SPTPlayerTrack *next = [idOf(state.track) isEqualToString:playing] ? upNextIn(state) : nil;
            NSString *nextID = idOf(next);
            if (!nextID || [nextID isEqualToString:playing]) return;
            remember(next, nextID);
            SGLyricsPrefetchNext(nextID);
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kNextWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (number != newest) return;
            if (SGLyricsFetching(playing)) SGLyricsFetch(playing, ask);
            else ask(nil);
        });
    });
}

// With a source of the mod's on, the walk for a track starts the moment the player moves to it and,
// for the track after it, while this one still plays (prefetchNext): Spotify asks for a track's lyrics within a
// beat of starting it and gives its card list about a second to load, so an answer that is already
// in is what puts the card there. The track is named here, so no walk waits for a name.
static void prefetch(SPTPlayerTrack *track, NSString *trackID) {
    // Spotify never asks for a local file's lyrics, so they are asked for and kept here, a source of the
    // mod's on or not (SGKaraokeRequestLyrics). The state is read on any thread, and the kept lines are
    // the main queue's.
    BOOL local = SGLocalFileIs(trackID);
    if (local) dispatch_async(dispatch_get_main_queue(), ^{ SGKaraokeRequestLyrics(trackID); });
    if (!sg_ownSources) return;
    if (!local) {
        SGLyricsPlaying(trackID, track);
        // Spotify asks for lyrics only online: offline it reads a downloaded song's from its own table and sends
        // nothing for LyricsHook to answer, so the lines (and the lyrics button) never came. The track playing is
        // asked for here, as when the app comes back (askForPlaying); it joins the walk just begun. Only with Pixie's
        // offline lyrics: without them there are no saved lines to show, and nothing changes.
        if (SGPixieOfflineLyricsOn()) dispatch_async(dispatch_get_main_queue(), ^{ askForPlaying(); });
    }
    prefetchNext(trackID);
}

// A music video is a track of its own, often one that no source has lyrics for. The song it was switched to from, or
// else the one Spotify pairs it with, is asked for then.
static NSString *songOfVideo(SPTPlayerTrack *track, NSString *trackID) {
    NSDictionary<NSString *, NSString *> *metadata = track.metadata;
    if (![@"video" isEqual:metadata[@"media.type"]]) return nil;
    for (NSString *key in @[@"requested_uri", @"audio_association"]) {
        NSString *uri = metadata[key];
        if (![uri hasPrefix:@"spotify:track:"]) continue;
        NSString *song = [uri substringFromIndex:@"spotify:track:".length];
        if (![song isEqualToString:trackID]) return song;
    }
    return nil;
}

static void noteVideo(SPTPlayerTrack *track, NSString *trackID) {
    NSString *song = songOfVideo(track, trackID), *title = track.trackTitle, *artist = track.artistName;
    dispatch_async(dispatch_get_main_queue(), ^{
        sg_video = song ? trackID : nil;
        sg_videoSong = song;
        sg_videoOwn = sg_videoFrom = sg_videoLines = nil;
        if (!song || !linesShown()) return;
        SGLyricsNoteTrackNames(song, title, artist);
        if (sg_lyrics[song]) announce(song);
        else SGKaraokeRequestLyrics(song);
    });
}

// A state the player reported or was asked for: a new track is remembered and its walk begun. From the
// -state hook on any thread, and from the player's own reports on the main one. The same track comes under another
// name and length when Spotify plays another recording than it had listed, a moment after it starts.
static void seen(SPTPlayerState *state) {
    SPTPlayerTrack *track = state.track;
    if (!track || track == sg_lastSeen) return;
    NSString *trackID = nil;
    BOOL renamed = NO;
    @synchronized (sg_seenTracks) {
        if (track == sg_lastSeen) return;
        sg_lastSeen = track;
        trackID = idOf(track);
        if (!trackID) return;
        NSString *names = [NSString stringWithFormat:@"%@\n%@\n%.0f", track.trackTitle, track.artistName, state.duration];
        renamed = [trackID isEqualToString:sg_lastSeenID];
        if (renamed && [names isEqualToString:sg_lastSeenNames]) return;
        sg_lastSeenID = trackID;
        sg_lastSeenNames = names;
        SGLRUSetPlaying(trackID);
    }
    remember(track, trackID);
    noteVideo(track, trackID);
    if (!renamed) prefetch(track, trackID);
    else if (sg_ownSources && !SGLocalFileIs(trackID)) SGLyricsPlaying(trackID, track);
}

// The -state hook runs only when something asks the player, which nothing may do with the app in the
// background and nothing on screen. The player's own reports come there too, so the next track's walk
// begins as it starts and its lines are in for the lock screen.
@interface SGKaraokeTrackWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGKaraokeTrackWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    seen(state);
}
@end

static SGKaraokeTrackWatcher *sg_trackWatcher;

%hook SPTEsperantoPlayer
- (id)state {
    if (!sg_player) sg_player = self;
    SPTPlayerState *state = %orig;
    seen(state);
    return state;
}
%end

%hook SPTDataLoaderService
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    received(session, task, data);
    %orig;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    completed(task, error);
    %orig;
}
%end

%hook _TtC26Connectivity_HttpClientKit20HttpClientURLSession
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    received(session, task, data);
    %orig;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    completed(task, error);
    %orig;
}
%end

// With nothing of the karaoke's on, the headers are still read for SGSpclientHeaders' other askers
// (Native iOS Music Haptics, which can be picked at any moment).
%group SGSpclientHeadersOnly
%hook SPTDataLoaderService
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    rememberHeaders(session, task);
    %orig;
}
%end

%hook _TtC26Connectivity_HttpClientKit20HttpClientURLSession
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    rememberHeaders(session, task);
    %orig;
}
%end
%end

// Whether anything shows the lines now: the redesign, the lock screen's lines, the mod's own sources, the lock screen's
// artwork with lyrics, the large cover's lyrics once they are picked with its button, or Karaoke following them. The
// Canvas add-on's lyrics switch alone keeps the player caught (the %ctor), not the fetches: a user who never picks the
// lyrics pays nothing.
static BOOL linesShown(void) {
    return SGRedesignedUI() || SGFlag(SGKeyLockScreenLyrics, NO) || SGLyricsEnabled()
        || SGLockArtworkShowsLyrics(SGLockScreenArtwork()) || (SGLockCoverLyricsWanted() && SGLockCoverLyricsPicked())
        || (SGSingOn() && SGSingFollowsLyrics());
}

BOOL SGKaraokeRuns(void) {
    return sg_lyrics != nil;
}

// The settings of the %ctor's test but the two that count in the restart bar by themselves, Lock screen lyrics and the
// sources.
void SGKaraokeReaderWillChange(void) {
    SGRestartWillChange(@"karaoke.reader", ^id {
        return @(SGKaraokeRuns() || SGSingFollowsLyrics() || SGLockArtworkShowsLyrics(SGLockScreenArtwork()) || SGLockCoverLyricsWanted());
    });
}

// Main queue only. Asks for the playing track's lines when something shows them and no look has them or is out. For when
// something changed that can bring them (Spotify can be asked now, the app is back), so no pause holds it.
static void askForPlaying(void) {
    [sg_nothingAt removeAllObjects];
    NSString *playing = SGKaraokePlayingTrack();
    if (playing && linesShown() && !sg_lyrics[playing] && !SGKaraokeLooking(playing)) SGKaraokeRequestLyrics(playing);
}

%ctor {
    // The sources that search by name learn the name from the player, so the player is caught
    // whenever one is on, not only for the redesign's lyrics and the lock screen. Karaoke reads the lines too when it
    // follows them, and asks for them itself.
    if (!SGRedesignedUI() && !SGFlag(SGKeyLockScreenLyrics, NO) && !SGLyricsEnabled() && !SGSingFollowsLyrics()
        && !SGLockArtworkShowsLyrics(SGLockScreenArtwork()) && !SGLockCoverLyricsWanted()) {
        %init(SGSpclientHeadersOnly);
        return;
    }
    sg_seenTracks = [[SGLRU alloc] initWithLimit:kSeenTracks];
    sg_seenTracks.slack = kSeenSlack;
    // The metadata hook remembers a track again only after SGLyricsNotesEmptied, so a batch let go must say so. Each
    // call makes every track's -metadata note rebuild, so it comes once per batch of kSeenSlack, not per track.
    sg_seenTracks.trimmed = ^{ SGLyricsNotesEmptied(); };
    sg_lyrics = [[SGLRU alloc] initWithLimit:kKeptTracks];
    sg_lyrics.spare = ^BOOL(NSString *track, NSArray<SGKaraokeLine *> *lines) {
        if ([sg_asking containsObject:track]) return YES;
        SPTPlayerState *state = playerState();
        return [track isEqualToString:idOf(state.track)] || [track isEqualToString:idOf(upNextIn(state))];
    };
    sg_lyrics.evicted = ^(NSString *track, NSArray<SGKaraokeLine *> *lines) { [sg_requested removeObject:track]; };
    sg_requested = [NSMutableSet set];
    sg_asking = [NSMutableSet set];
    sg_losses = [NSMutableDictionary dictionary];
    sg_pauses = [NSMutableDictionary dictionary];
    sg_nothingAt = [NSMutableDictionary dictionary];
    sg_looking = [NSMutableSet set];
    sg_askAfter = [NSMutableSet set];
    sg_ownSources = SGLyricsEnabled();
    // A rename gives the file playing a new lyrics key at once, with no new state from the player to
    // bring it here, so the new key is asked for now; the redesign's lyrics view shows what comes in.
    // Posted on the main thread.
    [NSNotificationCenter.defaultCenter addObserverForName:SGLocalFileEditsDidChangeNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        NSString *key = SGLocalFileLyricsKey(note.object);
        if (key && [key isEqualToString:SGKaraokePlayingTrack()]) SGKaraokeRequestLyrics(key);
    }];
    // An imported or deleted LRC file can change any local file's lyrics, found or missed: they are
    // forgotten, but for a look still out, and the file playing is asked for again.
    [NSNotificationCenter.defaultCenter addObserverForName:SGImportedLRCDidChangeNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        for (NSString *track in [sg_requested setByAddingObjectsFromArray:sg_lyrics.allKeys]) {
            if (!SGLocalFileIs(track) || [sg_looking containsObject:track]) continue;
            [sg_lyrics removeObjectForKey:track];
            [sg_requested removeObject:track];
            [sg_asking removeObject:track];
            [sg_losses removeObjectForKey:track];
            [sg_pauses removeObjectForKey:track];
        }
        NSString *playing = SGKaraokePlayingTrack();
        if (!SGLocalFileIs(playing)) return;
        SGKaraokeRequestLyrics(playing);
        announce(playing);
    }];
    // Spotify asks for a track's lyrics only while a page of its own shows them, so a track the player
    // moved on to in the background came back to the app with none, and the redesign's lyrics, which
    // ask for nothing themselves, stayed empty. They are asked for here as the app becomes active again,
    // which also follows Control Center, a call or Siri without the background.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) {
        askForPlaying();
    }];
    sg_trackWatcher = [SGKaraokeTrackWatcher new];
    SGAddPlayerStateObserver(sg_trackWatcher);
    %init;
    SGLog(@"karaoke: on");
    SGRequireClasses(@[
        @"SPTEsperantoPlayer", @"SPTPlayerState",
        @"SPTDataLoaderService", @"_TtC26Connectivity_HttpClientKit20HttpClientURLSession",
    ]);
}
