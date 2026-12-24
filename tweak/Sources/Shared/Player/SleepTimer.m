// The end of the album is read from the player's tracks to come: SPTPlayerTrack's provider (a property
// with its own ivar in the binary, beside albumURI and contextSource) and the metadata keys is_queued and
// autoplay.is_autoplay (strings in the binary) tell a track queued by hand or picked by autoplay from one
// of the album or playlist. What they read on a real queue is logged once each time the mode is set.
// The tracks to come are read only up to spotify:delimiter, the end of the context (issue #216).
#import <math.h>
#import "Core/SGLog.h"
#import "Core/SGPrefs.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/EpisodeStep.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/VitrineDJ/PlayerQueue.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"

static const NSTimeInterval kCheckEvery = 0.25;
// The end of track and end of album timers pause this close to the end, so the next track never starts.
static const NSTimeInterval kBeforeEnd = 0.5;
// The fade's depth: 60 dB down is as good as silent, and the pause takes it from there.
static const float kFadeDecibels = 60;
// The Fade out choices, by index, and the one unless another is picked.
static const NSTimeInterval kFades[] = {0, 10, 30, 60, 120};
static const NSInteger kFadeDefault = 2;
// The gain goes back to normal this long after the pause, once what was still on its way out has played.
static const NSTimeInterval kRestoreAfter = 1;

static SGSleepTimerMode sg_mode;
static NSDate *sg_end;
// The track and the context playing when it was set, by URI.
static NSString *sg_track, *sg_context;
static NSInteger sg_chapterStartMs = -1, sg_chapterEndMs = -1;
static NSInteger sg_lastChapterPosMs = -1;
static CFAbsoluteTime sg_lastChapterCheckTime = 0;
static BOOL sg_lastChapterPaused = NO;
static double sg_lastChapterSpeed = 1.0;
static dispatch_source_t sg_timer;
// Whether this timer's fade has started, so the log says so once.
static BOOL sg_fading;
// Until when a jump past the chapter's end is the mod's own skip of a segment, not the listener's seek.
static CFAbsoluteTime sg_skipUntil;
static NSUInteger sg_lastNativeType;
static NSDate *sg_ignoreNativeUntil;
// Repeat was on, and is off until End of album is done. Stored too: Spotify keeps repeat across launches, so one that ends
// while the timer waits leaves it to the next.
static BOOL sg_repeatHeld;
static NSString *const kRepeatHeld = @"spotifyglass.sleepTimer.repeatHeld";

void SGSleepTimerNoteNativeCleared(void) {
    sg_ignoreNativeUntil = [NSDate dateWithTimeIntervalSinceNow:3.0];
}

void SGSleepTimerNoteSkip(void) {
    sg_skipUntil = CFAbsoluteTimeGetCurrent() + 3;
}

void SGSleepTimerNoteStepBack(double seconds) {
    if (sg_chapterStartMs > 0) sg_chapterStartMs = MIN(sg_chapterStartMs, (NSInteger)(seconds * 1000));
}

// The gain this timer last set, -1 before its first check, which always sets it.
static float sg_gainSet = -1;

NSArray<NSString *> *SGSleepTimerFadeNames(void) {
    return @[@"Off", @"10 s", @"30 s", @"1 minute", @"2 minutes"];
}

NSInteger SGSleepTimerFadeChoice(void) {
    NSInteger index = SGInt(SGKeySleepTimerFade, kFadeDefault);
    return index >= 0 && index < (NSInteger)(sizeof kFades / sizeof *kFades) ? index : kFadeDefault;
}

NSTimeInterval SGSleepTimerFade(void) {
    return kFades[SGSleepTimerFadeChoice()];
}

SGSleepTimerMode SGSleepTimerCurrentMode(void) {
    return sg_mode;
}

NSDate *SGSleepTimerEnd(void) {
    return sg_mode == SGSleepTimerAtTime ? sg_end : nil;
}

float SGSleepTimerGain(NSTimeInterval left, NSTimeInterval fade) {
    if (fade <= 0 || left >= fade) return 1;
    return powf(10, -kFadeDecibels / 20 * (float)(1 - MAX(left, 0) / fade));
}

static BOOL metadataSays(SPTPlayerTrack *track, NSString *key) {
    NSDictionary *metadata = [track respondsToSelector:@selector(metadata)] ? track.metadata : nil;
    return [metadata isKindOfClass:NSDictionary.class] && [[metadata[key] description] isEqualToString:@"true"];
}

static NSString *providerOf(SPTPlayerTrack *track) {
    NSString *provider = [track respondsToSelector:@selector(provider)] ? track.provider : nil;
    return [provider isKindOfClass:NSString.class] ? provider : nil;
}

static BOOL isAutoplay(SPTPlayerTrack *track) {
    return [providerOf(track) isEqualToString:@"autoplay"] || metadataSays(track, @"autoplay.is_autoplay");
}

// A track of the album or playlist itself, not one queued by hand or picked by autoplay.
static BOOL isContextTrack(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")] || !SGURIString([(SPTPlayerTrack *)track URI])) return NO;
    return ![providerOf(track) isEqualToString:@"queue"] && !metadataSays(track, @"is_queued") && !isAutoplay(track);
}

BOOL SGSleepTimerOnLastOfContext(SPTPlayerState *state) {
    if (state.options.repeatingTrack) return YES;
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    SPTPlayerTrack *next = nil;
    for (id track in [future isKindOfClass:NSArray.class] ? future : @[]) {
        // The core ends the context with spotify:delimiter (provider context) and may list the album again past it
        // as stand-ins for its next round (docs/tweaks.md, the DJ's queue), so nothing past it is still to come.
        if ([track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]
            && [SGURIString([(SPTPlayerTrack *)track URI]) isEqualToString:@"spotify:delimiter"]) break;
        if (isContextTrack(track)) { next = track; break; }
    }
    return !next;
}

static NSInteger positionMsFromState(SPTPlayerState *state) {
    if (!state) return -1;
    double seconds = -1;
    if (state.isPaused && [state respondsToSelector:@selector(positionAsOfTimestamp)]) {
        seconds = state.positionAsOfTimestamp;
    } else if ([state respondsToSelector:@selector(position)]) {
        seconds = state.position;
    }
    if (!isfinite(seconds) || seconds < 0) return -1;
    return (NSInteger)(seconds * 1000.0);
}

static NSInteger currentPositionMs(SPTPlayerState *state) {
    NSInteger pos = positionMsFromState(state);
    if (pos >= 0) return pos;
    SPTPlayerState *reported = SGPlayerState();
    NSString *stateURI = SGURIString(state.track.URI);
    NSString *reportedURI = SGURIString(reported.track.URI);
    if (reported && (!stateURI.length || [reportedURI isEqualToString:stateURI])) {
        pos = positionMsFromState(reported);
        if (pos >= 0) return pos;
    }
    id karaoke = SGKaraokePlayer();
    SPTPlayerState *ks = [karaoke respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)karaoke state] : nil;
    NSString *ksURI = SGURIString(ks.track.URI);
    if (ksURI.length && (!stateURI.length || [ksURI isEqualToString:stateURI])) {
        pos = SGKaraokePositionMs();
        if (pos >= 0) return pos;
    }
    return -1;
}

static NSUInteger nativeTimerType(SPTPlayerState *state) {
    SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    return [native respondsToSelector:@selector(type)] ? native.type : 0;
}

NSTimeInterval SGSleepTimerTrackLeft(SPTPlayerState *state) {
    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    NSInteger position = currentPositionMs(state);
    return duration > 0 && position >= 0 ? MAX(0, duration - position / 1000.0) : -1;
}

// Repeating, the tracks to come go round without a mark where the album starts over (9.2.10: no delimiter, no index, the
// same UIDs each round, tracks not yet played among the ones before). Without repeat they end where the round does,
// shuffled or not, and turning it on again keeps the order.
static void holdRepeat(SPTPlayerState *state) {
    if (sg_mode != SGSleepTimerEndOfAlbum || !state.options.repeatingContext || state.options.repeatingTrack) return;
    if (!sg_repeatHeld) SGLog(@"sleep timer: repeat is off until the end of the album");
    sg_repeatHeld = YES;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:kRepeatHeld];
    [(id<SPTPlayer>)SGPlayer() setRepeatingContext:NO];
}

static void letRepeatGo(void) {
    id<SPTPlayer> player = SGPlayer();
    if (!sg_repeatHeld || !player) return;
    sg_repeatHeld = NO;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kRepeatHeld];
    // The DJ starts without repeat, which would play its first songs over and over.
    if (![SGURIString(player.state.contextURI) hasPrefix:SGDJMark]) [player setRepeatingContext:YES];
}

static void stopChecking(void) {
    letRepeatGo();
    if (sg_timer) dispatch_source_cancel(sg_timer);
    sg_timer = nil;
    sg_mode = SGSleepTimerOff;
    sg_end = nil;
    sg_track = nil;
    sg_context = nil;
    sg_chapterStartMs = -1;
    sg_chapterEndMs = -1;
    sg_lastChapterPosMs = -1;
    sg_lastChapterCheckTime = 0;
    sg_lastChapterPaused = NO;
    sg_lastChapterSpeed = 1.0;
    sg_fading = NO;
    sg_gainSet = -1;
}

static void resolveChapter(SPTPlayerState *state) {
    if (sg_mode != SGSleepTimerEndOfChapter) return;
    NSString *track = SGURIString(state.track.URI);
    if (sg_track.length && track.length && ![track isEqualToString:sg_track]) return;
    NSInteger position = currentPositionMs(state);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    double speed = ([state respondsToSelector:@selector(playbackSpeed)] && state.playbackSpeed > 0)
        ? state.playbackSpeed : 1.0;

    if (sg_chapterEndMs > 0 && position >= 0) {
        BOOL seekedBack = (sg_chapterStartMs > 0 && position + 1500 < sg_chapterStartMs);
        BOOL seekedForward = NO;
        if (!seekedBack && position >= sg_chapterEndMs && sg_lastChapterPosMs >= 0) {
            double dt = sg_lastChapterCheckTime > 0 ? MAX(0.0, now - sg_lastChapterCheckTime) : 0.0;
            double playDt = sg_lastChapterPaused ? 0.0 : dt;
            double rate = MAX(speed, sg_lastChapterSpeed > 0 ? sg_lastChapterSpeed : 1.0);
            double maxAdvance = playDt * rate * 1000.0 + 1200.0;
            seekedForward = now > sg_skipUntil && (position - sg_lastChapterPosMs) > maxAdvance;
        }
        if (seekedBack || seekedForward) {
            SGPodcastChapterTrace(@"sleep timer: seeked %@ the chapter (%ldms -> %ldms)",
                                  seekedBack ? @"back before" : @"past", (long)sg_lastChapterPosMs, (long)position);
            sg_chapterStartMs = -1;
            sg_chapterEndMs = -1;
            sg_fading = NO;
        }
    }

    if (sg_chapterEndMs <= 0) {
        SGPodcastChapter *chapter = SGPodcastChapterAt(state, position);
        // Where this timer paused the last time, the chapter is as good as over: the one after it is meant.
        if (chapter.endMs > 0 && position >= 0 && chapter.endMs - position < (kBeforeEnd + 0.5) * 1000 * MAX(speed, 1)) {
            chapter = SGPodcastChapterAt(state, chapter.endMs) ?: chapter;
        }
        if (chapter) {
            double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
            NSInteger durationMs = duration > 0 ? llround(duration * 1000.0) : 0;
            NSInteger resolvedEnd = chapter.endMs;
            if (resolvedEnd <= 0 || (durationMs > chapter.startMs && resolvedEnd > durationMs)) {
                resolvedEnd = durationMs;
            }
            if (resolvedEnd > 0) {
                sg_chapterStartMs = MIN(chapter.startMs, MAX(position, 0));
                sg_chapterEndMs = resolvedEnd;
                SGPodcastChapterTrace(@"sleep timer: locked chapter [%ld..%ld]ms at %ldms (dur=%.1fs)",
                                      (long)sg_chapterStartMs, (long)sg_chapterEndMs, (long)position, duration);
            }
        }
    }

    if (position >= 0) {
        sg_lastChapterPosMs = position;
        sg_lastChapterCheckTime = now;
        sg_lastChapterPaused = state.isPaused;
        sg_lastChapterSpeed = speed;
    }
}

static NSTimeInterval clampChapterLeft(SPTPlayerState *state, NSInteger position, NSInteger endMs) {
    if (position < 0) return -1;
    NSTimeInterval chapterLeft = MAX(0, (endMs - position) / 1000.0);
    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    if (duration > 0) {
        NSTimeInterval trackLeft = MAX(0, duration - position / 1000.0);
        return MIN(chapterLeft, trackLeft);
    }
    return chapterLeft;
}

// Seconds until the pause, or -1 when it is not in sight yet (a track whose length is not known, or the
// album still has tracks to go); 0 to pause now.
static NSTimeInterval secondsLeft(SPTPlayerState *state) {
    if (sg_mode == SGSleepTimerAtTime) return MAX(0, sg_end.timeIntervalSinceNow);
    if (!state) return -1;
    NSString *track = SGURIString(state.track.URI);
    if (!track.length) return -1;
    switch (sg_mode) {
        case SGSleepTimerEndOfTrack:
            // On the next track already, should the length not have been known.
            return !sg_track.length || [track isEqualToString:sg_track] ? SGSleepTimerTrackLeft(state) : 0;
        case SGSleepTimerEndOfAlbum: {
            NSString *context = SGURIString(state.contextURI);
            if (!(context == sg_context || [context isEqualToString:sg_context]) || isAutoplay(state.track)) return 0;
            return SGSleepTimerOnLastOfContext(state) ? SGSleepTimerTrackLeft(state) : -1;
        }
        case SGSleepTimerEndOfChapter: {
            if (sg_track.length && ![track isEqualToString:sg_track]) return 0;
            resolveChapter(state);
            if (sg_chapterEndMs > 0) {
                return clampChapterLeft(state, currentPositionMs(state), sg_chapterEndMs);
            }
            return SGSleepTimerTrackLeft(state);
        }
        default:
            return -1;
    }
}

// The fastest the speed goes: the speed menu's most, and the hold on the cover.
static const double kFastest = 3.5;

NSTimeInterval SGSleepTimerWait(NSTimeInterval left, NSTimeInterval fade, BOOL ofTrack) {
    if (left < 0) return 5;
    if (left - fade <= 1) return kCheckEvery;
    if (ofTrack) return MIN((left - fade - 0.5) / kFastest, 5);
    return MAX(MIN(left - fade - 0.5, 5), left - kFades[sizeof kFades / sizeof *kFades - 1] - 10);
}

dispatch_source_t SGSleepTimerMake(dispatch_block_t check) {
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(timer, check);
    dispatch_resume(timer);
    return timer;
}

void SGSleepTimerCheckIn(dispatch_source_t timer, NSTimeInterval seconds) {
    if (!timer) return;
    if (seconds < 0) seconds = 0;
    // By the clock on the wall, as the end is: a phone that slept past it checks as it wakes.
    dispatch_source_set_timer(timer, dispatch_walltime(NULL, (int64_t)(seconds * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER,
                              (uint64_t)(MIN(seconds / 10, 5) * NSEC_PER_SEC));
}

static SPTPlayerState *activePlayerAndState(id<SPTPlayer> *playerOut) {
    id mainPlayer = SGPlayer();
    id karaoke = SGKaraokePlayer();
    SPTPlayerState *mainState = [mainPlayer respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)mainPlayer state] : nil;
    SPTPlayerState *karaokeState = (karaoke && karaoke != mainPlayer && [karaoke respondsToSelector:@selector(state)])
        ? [(id<SPTPlayer>)karaoke state] : nil;
    SPTPlayerState *reported = SGPlayerState();

    NSString *mainURI = SGURIString(mainState.track.URI);
    NSString *karaokeURI = SGURIString(karaokeState.track.URI);
    NSString *reportedURI = SGURIString(reported.track.URI);

    if (sg_track.length) {
        if ([mainURI isEqualToString:sg_track]) {
            if (playerOut) *playerOut = mainPlayer;
            return mainState;
        }
        if ([reportedURI isEqualToString:sg_track]) {
            if (playerOut) *playerOut = mainPlayer ?: karaoke;
            return reported;
        }
        if ([karaokeURI isEqualToString:sg_track]) {
            if (playerOut) *playerOut = karaoke;
            return karaokeState;
        }
    }
    if (mainURI.length) {
        if (playerOut) *playerOut = mainPlayer;
        return mainState;
    }
    if (reportedURI.length) {
        if (playerOut) *playerOut = mainPlayer ?: karaoke;
        return reported;
    }
    if (karaokeURI.length) {
        if (playerOut) *playerOut = karaoke;
        return karaokeState;
    }
    if (playerOut) *playerOut = mainPlayer ?: karaoke;
    return mainState ?: reported ?: karaokeState;
}

static void check(void) {
    if (sg_mode == SGSleepTimerOff) return;
    id<SPTPlayer> player = nil;
    SPTPlayerState *state = activePlayerAndState(&player);
    if (sg_mode != SGSleepTimerAtTime) {
        NSString *track = SGURIString(state.track.URI), *context = SGURIString(state.contextURI);
        // Lost for a moment, which is no other track or album: the fade stays where it is until it is back.
        if (!state || !track.length || (sg_context.length && !context.length)) {
            if (sg_timer) SGSleepTimerCheckIn(sg_timer, sg_fading ? kCheckEvery : 5);
            return;
        }
        // Lost when the timer was set.
        if (!sg_track.length) sg_track = track;
        if (!sg_context.length) sg_context = context;
    }
    holdRepeat(state);
    NSTimeInterval left = secondsLeft(state);
    double speed = (sg_mode != SGSleepTimerAtTime && [state respondsToSelector:@selector(playbackSpeed)] && state.playbackSpeed > 1)
        ? state.playbackSpeed : 1;
    NSTimeInterval beforeEnd = kBeforeEnd * speed;
    BOOL up = left >= 0 && (sg_mode == SGSleepTimerAtTime ? left <= 0 : left < beforeEnd);
    if (!up) {
        NSTimeInterval fade = SGSleepTimerFade();
        // At the end of a track shorter than the fade, the fade starts with the track.
        double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
        if (sg_mode == SGSleepTimerEndOfChapter && sg_chapterEndMs > 0 && sg_chapterStartMs >= 0 && sg_chapterEndMs > sg_chapterStartMs) {
            duration = (sg_chapterEndMs - sg_chapterStartMs) / 1000.0;
        }
        if (sg_mode != SGSleepTimerAtTime && duration > 0) fade = MIN(fade, duration);
        float gain = left >= 0 ? SGSleepTimerGain(left, fade) : 1;
        if (gain < 1 && !sg_fading) {
            sg_fading = YES;
            SGLog(@"sleep timer: fading over %.0f s, %.1f s left (mode %ld, span %.1f s, at %ld ms)", fade, left, (long)sg_mode,
                  duration, (long)currentPositionMs(state));
        }
        if (gain != sg_gainSet) {
            sg_gainSet = gain;
            SGPlayerSetGain(gain);
        }
        if (sg_timer) SGSleepTimerCheckIn(sg_timer, SGSleepTimerWait(left, fade, sg_mode != SGSleepTimerAtTime));
        return;
    }
    SGSleepTimerMode mode = sg_mode;
    NSInteger endMs = sg_chapterEndMs;
    NSInteger posMs = currentPositionMs(state);
    stopChecking();
    if (!state.isPaused) {
        SGEpisodeTimerEnded();
        [player pause:nil];
    }
    SGLog(@"sleep timer: up (mode %ld), %@%@", (long)mode, state.isPaused ? @"already paused" : @"paused",
          SGSleepTimerFade() > 0 ? @"" : @", no fade (Off)");
    if (mode == SGSleepTimerEndOfChapter) {
        SGPodcastChapterTrace(@"sleep timer: paused for chapter end (at %ldms, target %ldms, alreadyPaused=%d, left=%.2fs)",
                              (long)posMs, (long)endMs, state.isPaused, left);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRestoreAfter * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sg_mode == SGSleepTimerOff) SGPlayerSetGain(1);
    });
}

// What the tracks to come say about themselves, once per End of album, so the phone's log shows whether
// the provider and the two keys read the way SGSleepTimerOnLastOfContext expects.
static void logQueue(SPTPlayerState *state) {
    NSMutableArray<NSString *> *seen = [NSMutableArray array];
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    for (id track in [future isKindOfClass:NSArray.class] ? future : @[]) {
        if (seen.count == 4) break;
        if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) continue;
        [seen addObject:[NSString stringWithFormat:@"provider %@ is_queued %@ autoplay %@ -> %@", providerOf(track),
                         [(SPTPlayerTrack *)track metadata][@"is_queued"], [(SPTPlayerTrack *)track metadata][@"autoplay.is_autoplay"], isContextTrack(track) ? @"album" : @"not album"]];
    }
    SGLog(@"sleep timer: end of album, context %@, playing provider %@, %lu to come, last of it %@: %@", SGURIString(state.contextURI),
          providerOf(state.track), (unsigned long)[future count], SGSleepTimerOnLastOfContext(state) ? @"yes" : @"no",
          [seen componentsJoinedByString:@"; "]);
}

@interface SGSleepTimerWake : NSObject <SGPlayerStateObserver>
@end

@implementation SGSleepTimerWake
- (void)playerStateDidChange:(SPTPlayerState *)state {
}
// A seek, a skip or a pause moves the end of a track: a check put off for later comes now.
// Also cancel Vitrine's timer if the user turns on Spotify's native sleep timer.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (sg_mode == SGSleepTimerOff) return letRepeatGo();
    NSUInteger nativeType = nativeTimerType(state);
    if (nativeType != 0 && sg_lastNativeType == 0 && (!sg_ignoreNativeUntil || sg_ignoreNativeUntil.timeIntervalSinceNow <= 0)) {
        SGPodcastChapterTrace(@"sleep timer: canceled because Spotify native timer turned on (type %lu)", (unsigned long)nativeType);
        stopChecking();
        SGPlayerSetGain(1);
        sg_lastNativeType = nativeType;
        return;
    }
    if (nativeType == 0) sg_ignoreNativeUntil = nil;
    sg_lastNativeType = nativeType;
    if (sg_timer && (sg_mode == SGSleepTimerEndOfTrack || sg_mode == SGSleepTimerEndOfAlbum || sg_mode == SGSleepTimerEndOfChapter)) {
        SGSleepTimerCheckIn(sg_timer, 0);
    }
}
@end

static void watchPlayer(void) {
    static SGSleepTimerWake *wake;   // the observers are held weakly
    if (!wake) SGAddPlayerStateObserver(wake = [SGSleepTimerWake new]);
}

__attribute__((constructor)) static void takeUpHeldRepeat(void) {
    sg_repeatHeld = [NSUserDefaults.standardUserDefaults boolForKey:kRepeatHeld];
    if (sg_repeatHeld) watchPlayer();
}

void SGSetSleepTimer(SGSleepTimerMode mode, NSTimeInterval seconds) {
    watchPlayer();
    static BOOL listens;
    if (!listens) {
        listens = YES;
        [NSNotificationCenter.defaultCenter addObserverForName:SGPodcastChaptersDidLoadNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            id loadedURI = note.object;
            BOOL failed = [note.userInfo[@"failed"] boolValue];
            dispatch_block_t handle = ^{
                if (sg_mode == SGSleepTimerEndOfChapter && [loadedURI isEqual:sg_track]) {
                    SPTPlayerState *cur = activePlayerAndState(NULL);
                    if ([SGURIString(cur.track.URI) isEqualToString:sg_track]) resolveChapter(cur);
                    if (sg_chapterEndMs <= 0) {
                        NSArray<SGPodcastChapter *> *loaded = SGPodcastChaptersForURI(sg_track);
                        if (failed || (loaded && !loaded.count)) {
                            sg_mode = SGSleepTimerEndOfTrack;
                            SGPodcastChapterTrace(@"sleep timer: %@ chapters %@, falling back to end of episode",
                                                  sg_track, failed ? @"unavailable" : @"empty");
                            SGLog(@"sleep timer: %@ has no chapters, falling back to end of episode", sg_track);
                        }
                    }
                    if (sg_timer) SGSleepTimerCheckIn(sg_timer, 0);
                }
            };
            if (NSThread.isMainThread) handle();
            else dispatch_async(dispatch_get_main_queue(), handle);
        }];
    }
    stopChecking();
    if (mode == SGSleepTimerOff || (mode == SGSleepTimerAtTime && seconds <= 0)) {
        sg_ignoreNativeUntil = nil;
        SGPlayerSetGain(1);
        return;
    }
    SPTPlayerState *state = activePlayerAndState(NULL);
    NSUInteger nativeType = nativeTimerType(state);
    if (!nativeType) nativeType = nativeTimerType(SGPlayerState());
    sg_lastNativeType = nativeType;
    sg_mode = mode;
    if (mode == SGSleepTimerAtTime) sg_end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    sg_track = SGURIString(state.track.URI);
    sg_context = SGURIString(state.contextURI);
    SGEpisodeTimerSet(state);
    if (mode == SGSleepTimerEndOfAlbum) logQueue(state);
    if (mode == SGSleepTimerEndOfChapter) {
        resolveChapter(state);
        if (sg_chapterEndMs <= 0 && [sg_track hasPrefix:@"spotify:episode:"]) {
            NSArray<SGPodcastChapter *> *known = SGPodcastChaptersForURI(sg_track);
            if (SGPodcastChaptersFailedForURI(sg_track) || (known && !known.count)) {
                sg_mode = SGSleepTimerEndOfTrack;
                SGLog(@"sleep timer: %@ has no chapters, falling back to end of episode", sg_track);
            } else if (!known) {
                SGPodcastChaptersPrefetch(sg_track);
            }
        }
    }
    SGLog(@"sleep timer: set (mode %ld, %.0f s), fade %.0f s", (long)mode, seconds, SGSleepTimerFade());
    sg_timer = SGSleepTimerMake(^{ check(); });
    check();
}

void SGSleepTimerAdd(NSTimeInterval seconds) {
    NSDate *end = SGSleepTimerEnd();
    NSTimeInterval from = end && end.timeIntervalSinceNow > 0 ? end.timeIntervalSinceNow : 0;
    SGSetSleepTimer(SGSleepTimerAtTime, from + seconds);
}
