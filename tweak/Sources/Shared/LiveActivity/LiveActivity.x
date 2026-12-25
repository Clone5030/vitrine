// Sends the activity a new state only when what its view shows changes: the lyrics' line, what is up
// next, the control menu's tab, track, shuffle, repeat or sleep timer, or a pause. A tick runs at each
// player change and seek, and a one-shot timer wakes it at the next lyric line, when a resend is due, and
// once a second while the app is in front (so a setting picked shows within a second). Spotify keeps
// playing in the background, where nothing but the line, the resend and the cover needs a wake. The sleep timer is
// Shared/Player/SleepTimer's, which keeps its own time; the card only sets it and shows it.
// The activity is started only while the app is in front, the one place ActivityKit allows it.
//
// The shortcuts (LiveActivityShared.swift's SGShortcutNotification) are answered here too, with the
// activity on or off: the control menu's actions, the like, Sing, and the same sleep timer, whose own clock
// runs whether anything here ticks or not.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <MediaPlayer/MediaPlayer.h>
#import "Core/SGCore.h"
#import "Shared/VitrineDJ/VitrineDJ.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PlayerVoice.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/Sing/Sing.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "LiveActivity.h"

API_AVAILABLE(ios(17.0))
@interface SGLiveActivityBridge : NSObject
@property (class, nonatomic, readonly) BOOL isShowing;
@property (class, nonatomic, readonly) NSString *showingID;
+ (NSDate *)startedAtFor:(NSString *)id;
@property (class, nonatomic, readonly) BOOL mayBeLeft;
@property (class, nonatomic, readonly) BOOL canStart;
+ (BOOL)showWithView:(NSInteger)view paused:(BOOL)paused line:(NSString *)line nextLine:(NSString *)nextLine
              titles:(NSArray<NSString *> *)titles artists:(NSArray<NSString *> *)artists uris:(NSArray<NSString *> *)uris
                 tab:(NSInteger)tab title:(NSString *)title artist:(NSString *)artist shuffle:(BOOL)shuffle repeatMode:(NSInteger)repeatMode
            timerEnd:(NSDate *)timerEnd timerEndOfTrack:(BOOL)timerEndOfTrack timerEndOfAlbum:(BOOL)timerEndOfAlbum timerEndOfChapter:(NSNumber *)timerEndOfChapter
                tint:(NSString *)tint trackStart:(NSDate *)trackStart trackEnd:(NSDate *)trackEnd pausedAt:(NSNumber *)pausedAt
         translation:(NSString *)translation cover:(NSData *)cover textSize:(NSInteger)textSize
           alignment:(NSInteger)alignment noLyrics:(BOOL)noLyrics withoutLyrics:(NSInteger)withoutLyrics
             colors:(NSInteger)colors accent:(NSString *)accent progressBar:(BOOL)progressBar showing:(NSString *)showing;
+ (void)end;
+ (void)endBeforeExit;
@end

// The control menu's tabs, SGLyricsAttributes.Tab's values.
typedef NS_ENUM(NSInteger, SGLiveActivityTab) {
    SGLiveActivityTabControls = 0,
    SGLiveActivityTabQueue,
    SGLiveActivityTabTimer,
};

// The longest wait in front, and while the cover is not read yet. Polling the lyrics four times a second
// woke a locked phone 240 times a minute; the line now wakes it only when it turns over.
static const NSTimeInterval kLooseTick = 1;
// Seconds between attempts to start one, so a refused request (activities turned off) is not retried every tick.
static const NSTimeInterval kStartRetry = 10;
// A card that has not changed for this long is sent again, so its stale date (the bridge's staleAfter,
// three times this) keeps moving on while Spotify runs, and runs out only once Spotify is gone.
static const NSTimeInterval kRefresh = 20;
// iOS ends a card 8 h after it starts and leaves it frozen on the lock screen for up to 4 h more. With Spotify in
// front, a card older than kRenewAfter (or of unknown age) is swapped for a fresh one; in the
// background, where none can start, the card is ended at kEndAfter, just short of the 8 h, so it goes rather than freezes.
static const NSTimeInterval kRenewAfter = 60 * 60;
static const NSTimeInterval kEndAfter = 8 * 60 * 60 - 5 * 60;
// With nothing playing for this long the card ends. Shorter, it may be the gap between two songs, and in the background
// an ended card cannot be started again.
static const NSTimeInterval kEmptyFor = 10;
static const NSTimeInterval kEmptyLate = 2;   // over the timer's leeway, a tenth of the wait
// Tracks up next: the queue view shows three on the lock screen and in the Dynamic Island, the
// control menu's queue tab three.
static const NSUInteger kUpNextQueue = 3;
static const NSUInteger kUpNextPanel = 3;
// The cover goes to the card in the state itself, which ActivityKit caps at 4 KB with everything else in
// it and encodes as JSON, the cover in base64: this many bytes of JPEG come to about 1.9 KB of it.
static const NSUInteger kCoverBytes = 1400;
// A new state takes about this long to show on the card, so the line is picked this far ahead and
// lands as it is sung rather than a beat after.
static const NSInteger kRenderLeadMs = 800;
// A track start this close to the one sent is the same start, rounded the other way.
static const NSTimeInterval kStartSlack = 1.5;
// The card's background is at most this light, as relative luminance (about #383838), so every white on
// it keeps 4.5:1: the dimmest, at 0.6, comes to about 5.3:1 there, the line itself over 11:1.
static const double kTintLuminance = 0.04;
// Colors' Artwork accent is at least this light, as relative luminance: about Spotify's green's, so a lit chip
// reads as well as it does in Spotify's colors, and text in it keeps over 5:1 on the lightest card,
// (0.48 + 0.05) / (0.04 + 0.05).
static const double kAccentLuminance = 0.48;

// Non-nil while the activity is on: every tick arms it for the next one. A strict GCD timer, as the lock screen's lyrics
// have: the main run loop's timers are throttled while the screen is off.
static dispatch_source_t sg_timer;
// Where the song was, how fast it went and when, as the timer was armed: a report that strays from it is a seek.
static NSInteger sg_armedMs = -1;
static double sg_armedSpeed;
static CFAbsoluteTime sg_armedAt;
// What the queue and panel views show of the queue and repeat as the timer was armed, which the player's change
// callback does not report; @"" in the lyrics view.
static NSString *sg_armedQueue;
static NSString *sg_shown;
static NSArray *sg_shownFields;   // the fields sg_shown was built from, as read
static NSString *sg_missingLyrics;
// The tracks whose look for lyrics ended (SGKaraokeLinesKeptNotification), with lines or without: a set, since
// the track up next is looked up too, ahead of the one playing.
// ponytail: grows by one short ID a track for the session; clear it on a track change if that ever matters.
static NSMutableSet<NSString *> *sg_lookEnded;
static NSDate *sg_lastStart;
// When a start was refused (activities off, or the request failed), leaving none showing.
static NSDate *sg_refusedAt;
static NSDate *sg_lastSent;
static NSDate *sg_emptySince;   // when the player was first seen with no track under a card sent; nil with one
static SGLiveActivityTab sg_tab;

static void tick(void) API_AVAILABLE(ios(17.0));
// When ActivityKit last said none is showing, with the app in the background; until kRefresh on, nothing is sent.
static NSDate *sg_noneAt;

// In the background with none showing, as ActivityKit said within kRefresh, or a start refused within kStartRetry
// (only send() starts one, so none can be showing): send() sends nothing.
static BOOL heldBack(void) {
    if (sg_refusedAt && -sg_refusedAt.timeIntervalSinceNow < kStartRetry) return YES;
    return sg_noneAt && -sg_noneAt.timeIntervalSinceNow < kRefresh
        && UIApplication.sharedApplication.applicationState != UIApplicationStateActive;
}

// Sends `shown`, what the activity is to show as one string, unless it is showing that already and was
// sent within kRefresh; starts the activity when there is none and the app is in front.
static void send(NSString *shown, NSArray *fields, BOOL (^show)(NSString *showing)) API_AVAILABLE(ios(17.0)) {
    // ActivityKit is asked only when there is something to send: each question is a round trip to the system,
    // and this runs at every tick. An activity ended from outside is started again within kRefresh.
    if ([shown isEqualToString:sg_shown] && -sg_lastSent.timeIntervalSinceNow < kRefresh) return;
    if (heldBack()) return;
    sg_noneAt = nil;
    BOOL background = UIApplication.sharedApplication.applicationState != UIApplicationStateActive;
    // Asked once a send, and handed on to show(), which would otherwise ask again.
    NSString *showing = SGLiveActivityBridge.showingID;
    NSDate *started = showing ? [SGLiveActivityBridge startedAtFor:showing] : nil;
    NSTimeInterval age = started ? -started.timeIntervalSinceNow : 0;
    // In front, only when a fresh one can start: activities turned off since would leave none.
    if (showing && (background ? age > kEndAfter : (!started || age > kRenewAfter) && SGLiveActivityBridge.canStart)) {
        SGLog(@"live activity: %.0f min old, %@", age / 60, background ? @"ended before iOS freezes it" : @"started again");
        [SGLiveActivityBridge end];
        sg_lastStart = nil;
        showing = nil;
    }
    if (!showing) {
        if (background) {
            // Nothing to send to, and none can start in the background: asked again after kRefresh.
            static NSUInteger told;
            if (told++ < 5) SGLog(@"live activity: none showing, not sent in the background");
            sg_noneAt = [NSDate date];
            return;
        }
        if (sg_lastStart && -sg_lastStart.timeIntervalSinceNow < kStartRetry) return;
        sg_lastStart = [NSDate date];
    }
    sg_shown = shown;
    sg_shownFields = fields;
    sg_lastSent = [NSDate date];
    sg_refusedAt = show(showing) ? nil : [NSDate date];
}

// A track's URI as a string; the player hands out NSURL or NSString.
static NSString *uriOf(SPTPlayerTrack *track) {
    id uri = track.URI;
    if ([uri isKindOfClass:NSURL.class]) return [(NSURL *)uri absoluteString];
    return [uri isKindOfClass:NSString.class] ? uri : nil;
}

// The state's first `limit` tracks up next, skipping what is not a track or has no title or URI. The queue can
// hold hundreds, and the cards show three.
static NSArray<SPTPlayerTrack *> *upNext(SPTPlayerState *state, NSUInteger limit) {
    NSMutableArray<SPTPlayerTrack *> *tracks = [NSMutableArray array];
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    for (id track in [future isKindOfClass:NSArray.class] ? future : @[]) {
        if (![track isKindOfClass:objc_getClass("SPTPlayerTrack")]) continue;
        if (![(SPTPlayerTrack *)track trackTitle].length || !uriOf(track)) continue;
        [tracks addObject:track];
        if (tracks.count == limit) break;
    }
    return tracks;
}

// The lyrics' player, or the mod's own while nothing reads the lyrics (the %ctor of Shared/Lyrics/KaraokeSource.x).
static id<SPTPlayer> songPlayer(void) {
    return SGKaraokePlayer() ?: SGPlayer();
}

// SGKaraokePositionMs of that player, -1 without a state.
static NSInteger songMs(void) {
    SPTPlayerState *state = songPlayer().state;
    return state ? (NSInteger)((state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000) : -1;
}

// 0 off, 1 the playlist or album, 2 the track.
static NSInteger repeatModeOf(SPTPlayerOptions *options) {
    return options.repeatingTrack ? 2 : options.repeatingContext ? 1 : 0;
}

// The line being sung and the one after it; before the first line, between lines and without lyrics
// at all, a note holds the place. `none` says the track has no timed lines to follow, no lyrics or plain text,
// and only once a look for them has ended and no other is under way: a look that never ends, as with
// EeveeSpotify answering the lyrics, leaves the track in the note's place without the line saying so.
// `changeMs` is the song ms until the line can next change, left as it is while paused or with nothing to follow.
static NSString *lyricsLine(NSString *trackID, NSString **next, NSString **translation, BOOL *none, NSInteger *changeMs) {
    NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesForTrack(trackID);
    if (!lines) {
        SGKaraokeRequestLyrics(trackID);
        if (trackID && ![trackID isEqualToString:sg_missingLyrics]) {
            sg_missingLyrics = trackID;
            SGLog(@"live activity: no lyrics yet for %@", trackID);
        }
    }
    // Plain text has no line being sung: the note, as for a track with no lyrics.
    if (lines && SGKaraokeLinesTiming(lines) == SGKaraokeTimingNone) lines = nil;
    if (lines && SGFlag(SGKeyLiveActivityTranslation, NO)) SGLyricsSyncSavedTranslationOnce(trackID, lines);
    // What has no track ID, an episode, is never looked up.
    *none = !lines && (!trackID || ([sg_lookEnded containsObject:trackID] && !SGKaraokeLooking(trackID)));
    NSInteger position = SGKaraokePositionMs();
    BOOL known = position >= 0;
    if (known && !SGPlayerState().isPaused) position += kRenderLeadMs;
    // Below 0 at a track's start under a long delay, where the first line's wake is still to be armed.
    if (known) position -= SGKaraokeDelayMs();
    // With two voices at once, the one that came in first, and the one singing over it as the next.
    NSInteger index = SGKaraokeLeadLine(lines, position);
    // Only the lyrics follow the song line by line, and only while it plays; the bar runs by itself from its dates.
    if (lines && known && !SGPlayerState().isPaused) *changeMs = SGKaraokeMsToChange(lines, position, -1);
    BOOL replace = SGFlag(SGKeyLyricsRomanised, NO) && SGFlag(SGKeyLyricsRomanisedReplace, NO);
    BOOL japanese = replace && SGLyricsLooksJapanese(lines);
    if (index + 1 < (NSInteger)lines.count) {
        SGKaraokeLine *nextLine = lines[index + 1];
        if (replace) nextLine = SGLyricsRomanisedLine(nextLine, japanese) ?: nextLine;
        *next = SGKaraokeLineText(nextLine);
    } else {
        *next = @"";
    }
    if (index < 0) return @"♪";
    SGKaraokeLine *current = lines[index];
    if (replace) current = SGLyricsRomanisedLine(current, japanese) ?: current;
    if (SGKaraokeInBreak(lines, index, position)) return @"♪";
    *translation = current.translation;
    return SGKaraokeLineText(current);
}

// The cover for the card, read once a track from Spotify's now playing artwork: its color, darkened so
// white text keeps its contrast, and a small JPEG of it. At a track change the player moves a moment
// before Spotify hands over the new artwork, so it is read only once the now playing title is the
// track's (as Shared/LockScreenLyrics/LyricsArtwork.x does); until then the last track's stays. Spotify
// hands over a placeholder first and the cover after it, a new artwork object each time, so a new
// object for the same track is read again. What has no track ID, an episode, goes by its URI, and shows
// no cover until its own is in.
static NSString *sg_artTrack, *sg_tint, *sg_accent;
static NSData *sg_cover;
static __weak id sg_artObject;

// The cover at the largest of a few sizes whose JPEG fits kCoverBytes, drawn in device RGB so no color
// profile rides along; nil when none fits.
static NSData *coverJPEG(CGImageRef image) {
    for (NSNumber *side in @[@56, @48, @40, @32]) {
        size_t pixels = side.unsignedIntegerValue;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(NULL, pixels, pixels, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(space);
        if (!context) return nil;
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake(0, 0, pixels, pixels), image);
        CGImageRef small = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
        NSData *data = small ? UIImageJPEGRepresentation([UIImage imageWithCGImage:small], 0.5) : nil;
        CGImageRelease(small);
        if (data.length && data.length <= kCoverBytes) return data;
    }
    return nil;
}

// A channel of 0 to 255 as light, the sRGB curve undone.
static double linear(double channel) {
    channel /= 255;
    return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4);
}

// The card's background, RRGGBB: at most 0.55 of the cover's color, the rest black, and darker still
// until it is no lighter than kTintLuminance. At a fixed 0.55 a white or yellow cover came out #8C8C8C.
static NSString *tintOf(double red, double green, double blue) {
    double keep = 0.55;
    while (keep > 0 && 0.2126 * linear(red * keep) + 0.7152 * linear(green * keep) + 0.0722 * linear(blue * keep) > kTintLuminance) keep -= 0.01;
    keep = MAX(keep, 0);
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)(red * keep), (int)(green * keep), (int)(blue * keep)];
}

// Colors' Artwork accent, RRGGBB: the cover's color mixed with white until it is at least kAccentLuminance.
static NSString *accentOf(double red, double green, double blue) {
    double white = 0;
    while (white < 1 && 0.2126 * linear(red + (255 - red) * white) + 0.7152 * linear(green + (255 - green) * white)
                        + 0.0722 * linear(blue + (255 - blue) * white) < kAccentLuminance) white += 0.02;
    white = MIN(white, 1);
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)(red + (255 - red) * white), (int)(green + (255 - green) * white),
            (int)(blue + (255 - blue) * white)];
}

// What the cover of the track playing is kept under.
static NSString *artKey(SPTPlayerState *state) {
    return SGKaraokePlayingTrack() ?: uriOf(state.track);
}

static void readArtwork(SPTPlayerState *state) {
    NSString *key = artKey(state);
    if (!SGKaraokePlayingTrack() && ![key isEqualToString:sg_artTrack]) {
        sg_artTrack = sg_tint = sg_accent = nil;
        sg_cover = nil;
    }
    if (!key) return;
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    if (![info[MPMediaItemPropertyTitle] isEqual:state.track.trackTitle]) return;
    MPMediaItemArtwork *artwork = info[MPMediaItemPropertyArtwork];
    if ([key isEqualToString:sg_artTrack] && artwork == sg_artObject) return;
    sg_artObject = artwork;
    UIImage *image = [artwork isKindOfClass:MPMediaItemArtwork.class] ? [artwork imageWithSize:CGSizeMake(64, 64)] : nil;
    if (!image.CGImage) return;
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return;
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), image.CGImage);
    CGContextRelease(context);
    sg_artTrack = key;
    sg_tint = tintOf(pixel[0], pixel[1], pixel[2]);
    sg_accent = accentOf(pixel[0], pixel[1], pixel[2]);
    sg_cover = coverJPEG(image.CGImage);
    static int logged;
    if (logged++ < 6) SGLog(@"live activity: cover of %@, %lu bytes", key, (unsigned long)sg_cover.length);
}

// The repeat mode and the URIs of the tracks up next that the queue and panel views show, as one string; @"" in the
// lyrics view, which shows neither.
static NSString *queueMark(SPTPlayerState *state) {
    if (SGInt(SGKeyLiveActivityView, SGLiveActivityLyrics) == SGLiveActivityLyrics) return @"";
    NSMutableString *mark = [NSMutableString stringWithFormat:@"%ld", (long)repeatModeOf(state.options)];
    for (SPTPlayerTrack *track in upNext(state, MAX(kUpNextQueue, kUpNextPanel))) [mark appendFormat:@"\n%@", uriOf(track)];
    return mark;
}

// Whether the cover is still to be read for the track playing: looked for each kLooseTick, for kStartRetry at most a
// track, so a track whose cover never comes (no artwork, no URI) does not keep waking the phone.
static BOOL awaitingCover(void) {
    static NSString *track;
    static CFAbsoluteTime since;
    NSString *playing = artKey(songPlayer().state);
    if (playing == sg_artTrack || [playing isEqualToString:sg_artTrack]) return NO;
    if (!(playing == track || [playing isEqualToString:track])) {
        track = playing;
        since = CFAbsoluteTimeGetCurrent();
    }
    return CFAbsoluteTimeGetCurrent() - since < kStartRetry;
}

// The next tick, `changeMs` of the song from now at the lyrics' next change, at the sleep timer's end, within
// kLooseTick while the app is in front or the cover is awaited, and kRefresh at most, which covers a resend and the
// end of heldBack well enough for a keepalive.
static void arm(NSInteger changeMs) API_AVAILABLE(ios(17.0)) {
    SPTPlayerState *state = SGPlayerState();
    double speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
    NSTimeInterval wait = kRefresh;
    NSTimeInterval sleepIn = SGSleepTimerEnd().timeIntervalSinceNow;
    if (sleepIn > 0) wait = MIN(wait, sleepIn + 0.5);
    BOOL front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    if (front || awaitingCover()) wait = MIN(wait, kLooseTick);
    if (sg_emptySince) wait = MIN(wait, MAX(0, kEmptyFor + sg_emptySince.timeIntervalSinceNow));
    // A ms on, past the truncation of the position; the line is the one wake that has to be on time.
    NSTimeInterval line = changeMs > 0 ? (changeMs + 1) / 1000.0 / speed : -1;
    BOOL exact = line > 0 && line < wait;
    if (exact) wait = line;
    sg_armedMs = songMs();
    sg_armedSpeed = speed;
    sg_armedAt = CFAbsoluteTimeGetCurrent();
    sg_armedQueue = queueMark(state);
    dispatch_source_set_timer(sg_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER,
                              (uint64_t)((exact ? 0.05 : wait / 10) * NSEC_PER_SEC));
}

// The player has no track: the card would keep the last song up. Only one sent by this launch ends: before that the
// player's track is not in yet, and a card left from the launch before waits for it.
static void endWhenEmpty(void) API_AVAILABLE(ios(17.0)) {
    if (!sg_shown) return;
    NSTimeInterval empty = -sg_emptySince.timeIntervalSinceNow;
    // Well past the tick arm() set for it, Spotify was suspended meanwhile and may be waking to play: counted again.
    if (!sg_emptySince || empty > kEmptyFor + kEmptyLate) {
        sg_emptySince = [NSDate date];
        return;
    }
    if (empty < kEmptyFor) return;
    [SGLiveActivityBridge end];
    SGLog(@"live activity: ended, nothing playing for %.0f s", kEmptyFor);
    sg_shown = nil;
    sg_shownFields = nil;
    sg_lastStart = nil;
    sg_emptySince = nil;
}

// Answers the song ms until the lyrics' line can next change, -1 for none.
static NSInteger update(void) API_AVAILABLE(ios(17.0)) {
    NSInteger changeMs = -1;
    id<SPTPlayer> player = songPlayer();
    SPTPlayerState *state = SGPlayerVoiceShown(player.state);
    SPTPlayerTrack *track = state.track;
    // Not without a state, or with a track whose title is still to come: neither says that nothing plays.
    if (state && !track) {
        endWhenEmpty();
        return changeMs;
    }
    sg_emptySince = nil;
    if (!track.trackTitle.length) return changeMs;
    NSString *trackID = SGKaraokePlayingTrack();

    NSInteger view = SGInt(SGKeyLiveActivityView, SGLiveActivityLyrics);
    BOOL paused = state.isPaused;
    // send() would send nothing yet, so nothing is worked out for it.
    // The lyrics are still asked for, so they are there when it sends again.
    if (heldBack()) {
        if (view == SGLiveActivityLyrics && !SGKaraokeLinesForTrack(trackID)) SGKaraokeRequestLyrics(trackID);
        return changeMs;
    }
    NSString *line = @"", *next = @"", *translation = nil;
    BOOL noLyrics = NO;
    if (view == SGLiveActivityLyrics) line = lyricsLine(trackID, &next, &translation, &noLyrics, &changeMs);
    if (!SGFlag(SGKeyLiveActivityTranslation, NO)) translation = nil;
    NSInteger textSize = view == SGLiveActivityLyrics ? SGInt(SGKeyLiveActivityTextSize, SGLiveActivityTextMedium) : SGLiveActivityTextMedium;
    NSInteger alignment = SGInt(SGKeyLiveActivityAlignment, SGLiveActivityAlignCenter);
    NSInteger withoutLyrics = SGInt(SGKeyLiveActivityWithoutLyrics, SGLiveActivityWithoutLyricsNote);
    readArtwork(state);
    NSString *tint = sg_tint;
    // Artwork off: no cover anywhere, the Dynamic Island's note in its place; the color is still the cover's.
    NSData *cover = SGEnabled(SGKeyLiveActivityArtwork) ? sg_cover : nil;
    NSInteger colors = SGInt(SGKeyLiveActivityColors, SGLiveActivityColorsSpotify);
    NSString *accent = colors == SGLiveActivityColorsArtwork ? sg_accent : nil;
    BOOL progressBar = SGEnabled(SGKeyLiveActivityProgressBar);
    // The bar runs by itself from where the track started; paused, it holds at the share played.
    double duration = [state respondsToSelector:@selector(duration)] ? state.duration : 0;
    NSInteger position = songMs();
    NSDate *trackStart = nil, *trackEnd = nil;
    NSNumber *pausedAt = nil;
    static NSDate *sentStart;
    if (duration > 0 && position >= 0) {
        // The bar runs by the clock, so at another speed the track's times are scaled to it: the start then stays
        // where it is as the track plays, and is not sent again every few seconds.
        double played = position / 1000.0, speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
        trackStart = [NSDate dateWithTimeIntervalSinceNow:-played / speed];
        trackStart = [NSDate dateWithTimeIntervalSince1970:round(trackStart.timeIntervalSince1970)];
        // Playing, the start only moves on a seek or a new track; paused, it creeps on with the clock and
        // the bar is drawn from pausedAt, so it is left out of what tells a new state.
        if (paused) pausedAt = @(MIN(1, played / duration));
        else if (sentStart && fabs([trackStart timeIntervalSinceDate:sentStart]) < kStartSlack) trackStart = sentStart;
        else sentStart = trackStart;
        trackEnd = [trackStart dateByAddingTimeInterval:duration / speed];
    }

    NSMutableArray<NSString *> *titles = [NSMutableArray array], *artists = [NSMutableArray array], *uris = [NSMutableArray array];
    if (view != SGLiveActivityLyrics) {
        NSUInteger limit = view == SGLiveActivityQueue ? kUpNextQueue : kUpNextPanel;
        for (SPTPlayerTrack *upcoming in upNext(state, limit)) {
            [titles addObject:upcoming.trackTitle];
            [artists addObject:upcoming.artistName ?: @""];
            [uris addObject:uriOf(upcoming)];
        }
    }

    BOOL panel = view == SGLiveActivityPanel;
    // Every view sends the track, which Apple Watch and CarPlay show beside the cover.
    NSString *title = track.trackTitle ?: @"", *artist = track.artistName ?: @"";
    BOOL shuffle = panel && state.options.shufflingContext;
    NSInteger repeatMode = panel ? repeatModeOf(state.options) : 0;
    NSInteger tab = panel ? sg_tab : 0;
    SGSleepTimerMode sleepMode = SGSleepTimerCurrentMode();
    NSDate *sleepEnd = SGSleepTimerEnd();
    // Whether the timer waits for the chapter's end, nil when none plays. Read for the timer page, which offers it.
    NSNumber *chapterTimer = sleepMode == SGSleepTimerEndOfChapter ? @YES : nil;
    if (!chapterTimer && panel && tab == SGLiveActivityTabTimer) {
        SGPodcastChaptersPrefetch(SGURIString(track.URI));
        if (SGPodcastChapterAt(state, position)) chapterTimer = @NO;
    }

    // The fields as read, before the string below is built from them: equal fields give an equal string, which
    // send would set aside, so the string and its two dozen pieces are built only once a field moved or kRefresh
    // has passed. The string stays what send compares, as two fields with a line break between them could read as
    // one. The small numbers are tagged pointers, so this is one array a tick.
    NSArray *fields = @[@(view), @(paused), line, next, @(tab), title, artist, @(shuffle), @(repeatMode),
        @((long long)sleepEnd.timeIntervalSince1970), @(sleepMode), tint ?: @"", translation ?: @"",
        paused ? @0 : @((long long)trackStart.timeIntervalSince1970), paused ? @0 : @((long long)trackEnd.timeIntervalSince1970),
        paused ? @(round(pausedAt.doubleValue * 100)) : @0,
        cover ? sg_artTrack : @"", @(textSize), @(alignment), @(noLyrics), @(withoutLyrics), @(colors), accent ?: @"", @(progressBar),
        chapterTimer ?: @"", titles, artists, uris];
    if ([fields isEqualToArray:sg_shownFields] && -sg_lastSent.timeIntervalSinceNow < kRefresh) return changeMs;

    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObjects:@(view).stringValue, paused ? @"1" : @"0", line, next,
        @(tab).stringValue, title, artist, shuffle ? @"1" : @"0", @(repeatMode).stringValue,
        @((long long)sleepEnd.timeIntervalSince1970).stringValue, @(sleepMode).stringValue, tint ?: @"", translation ?: @"",
        paused ? @"" : @((long long)trackStart.timeIntervalSince1970).stringValue,
        paused ? @"" : @((long long)trackEnd.timeIntervalSince1970).stringValue, paused ? @(round(pausedAt.doubleValue * 100)).stringValue : @"",
        cover ? sg_artTrack : @"", @(textSize).stringValue, @(alignment).stringValue, noLyrics ? @"1" : @"0",
        @(withoutLyrics).stringValue, @(colors).stringValue, accent ?: @"", progressBar ? @"1" : @"0", chapterTimer.stringValue ?: @"", nil];
    for (NSUInteger i = 0; i < titles.count; i++) [parts addObject:[NSString stringWithFormat:@"%@\t%@\t%@", titles[i], artists[i], uris[i]]];
    send([parts componentsJoinedByString:@"\n"], fields, ^BOOL(NSString *showing) {
        return [SGLiveActivityBridge showWithView:view paused:paused line:line nextLine:next titles:titles artists:artists uris:uris
                                        tab:tab title:title artist:artist shuffle:shuffle repeatMode:repeatMode
                                   timerEnd:sleepEnd timerEndOfTrack:sleepMode == SGSleepTimerEndOfTrack
                            timerEndOfAlbum:sleepMode == SGSleepTimerEndOfAlbum
                          timerEndOfChapter:chapterTimer
                                       tint:tint trackStart:trackStart trackEnd:trackEnd pausedAt:pausedAt translation:translation
                                      cover:cover textSize:textSize alignment:alignment noLyrics:noLyrics
                              withoutLyrics:withoutLyrics colors:colors accent:accent progressBar:progressBar showing:showing];
    });
    return changeMs;
}

static void tick(void) API_AVAILABLE(ios(17.0)) {
    if (sg_timer) arm(update());
}

// Main thread. A tick on the next pass, one however many events ask: a pause or a new track is both a report that
// strays and a change, and a batch translation posts once a chunk.
static void tickSoon(void) API_AVAILABLE(ios(17.0)) {
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        pending = NO;
        tick();
    });
}

// A tap on a track up next: skips ahead to it, found again by its URI in case the queue moved since
// the card was drawn. NO while nothing is up next, as at a launch in the background.
static BOOL playQueued(NSString *uri) {
    id<SPTPlayer> player = songPlayer();
    SPTPlayerTrack *target = nil;
    NSArray<SPTPlayerTrack *> *tracks = upNext(player.state, NSUIntegerMax);
    if (!tracks.count) return NO;
    for (SPTPlayerTrack *track in tracks) {
        if ([uriOf(track) isEqualToString:uri]) { target = track; break; }
    }
    if (!target || ![player respondsToSelector:@selector(skipToNextTrackWithOptions:track:)]) {
        SGLog(@"live activity: cannot play %@ (in the queue: %@, player %@)", uri, target ? @"yes" : @"no", player ? NSStringFromClass([player class]) : @"nil");
        return YES;
    }
    id result = [player skipToNextTrackWithOptions:nil track:target];
    SGLog(@"live activity: play %@ -> %@", uri, result);
    return YES;
}

// A tap in the control menu, one of SGLiveActivityActionIntent's actions.
static void runAction(NSString *action) {
    id<SPTPlayer> player = songPlayer();
    SPTPlayerState *state = player.state ?: SGPlayerState();
    NSArray<NSString *> *parts = [action componentsSeparatedByString:@":"];
    NSString *name = parts.firstObject, *value = parts.count > 1 ? parts[1] : @"";
    id result = nil;
    if ([name isEqualToString:@"tab"]) {
        sg_tab = MAX(SGLiveActivityTabControls, MIN(SGLiveActivityTabTimer, value.integerValue));
    } else if ([name isEqualToString:@"toggle"]) {
        result = state.isPaused ? [player resume:nil] : [player pause:nil];
    } else if ([name isEqualToString:@"previous"]) {
        result = [player skipToPreviousTrackWithOptions:nil];
    } else if ([name isEqualToString:@"next"]) {
        result = [player skipToNextTrackWithOptions:nil];
    } else if ([name isEqualToString:@"shuffle"]) {
        result = [player setShufflingContext:!state.options.shufflingContext];
    } else if ([name isEqualToString:@"repeat"]) {
        // Off, then the playlist or album, then the track, then off again, the way Spotify's button goes.
        switch (repeatModeOf(state.options)) {
            case 0: result = [player setRepeatingContext:YES]; break;
            case 1: result = [player setRepeatingTrack:YES]; break;
            default:
                [player setRepeatingContext:NO];
                result = [player setRepeatingTrack:NO];
        }
    } else if ([name isEqualToString:@"timer"]) {
        BOOL valid = [value isEqualToString:@"cancel"] || [value isEqualToString:@"track"]
            || [value isEqualToString:@"album"] || [value isEqualToString:@"chapter"]
            || [value isEqualToString:@"add"] || value.integerValue > 0;
        if (!valid) {
            SGLog(@"live activity: unknown timer value %@", value);
            return;
        }
        SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
        if ([native respondsToSelector:@selector(type)] && native.type != 0 &&
            [player respondsToSelector:@selector(setSleepTimer:durationSeconds:options:loggingParams:)]) {
            SGSleepTimerNoteNativeCleared();
            @try {
                [(id<SGPlayerSleepTimerControl>)player setSleepTimer:0 durationSeconds:nil options:nil loggingParams:nil];
            } @catch (__unused NSException *e) {}
        }
        if ([value isEqualToString:@"cancel"]) SGSetSleepTimer(SGSleepTimerOff, 0);
        else if ([value isEqualToString:@"track"]) SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
        else if ([value isEqualToString:@"album"]) SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
        else if ([value isEqualToString:@"chapter"]) {
            NSString *trackURI = SGURIString(state.track.URI);
            BOOL isEpisode = [trackURI hasPrefix:@"spotify:episode:"];
            if (SGPodcastChapterAt(state, songMs()) || (isEpisode && !SGPodcastChaptersForURI(trackURI) && !SGPodcastChaptersFailedForURI(trackURI))) {
                SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
            } else {
                SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
            }
        }
        else if ([value isEqualToString:@"add"]) SGSleepTimerAdd(15 * 60);
        else SGSetSleepTimer(SGSleepTimerAtTime, value.integerValue * 60);
    } else {
        SGLog(@"live activity: unknown action %@", action);
        return;
    }
    SGLog(@"live activity: %@ -> %@", action, result);
}

// What a shortcut set the sleep timer to, for Siri to say.
static NSString *sleepTimerText(void) {
    SPTPlayerState *state = songPlayer().state ?: SGPlayerState();
    BOOL isEpisode = [SGURIString(state.track.URI) hasPrefix:@"spotify:episode:"];
    BOOL isPodcast = isEpisode || [SGURIString(state.contextURI) hasPrefix:@"spotify:show:"];
    switch (SGSleepTimerCurrentMode()) {
        case SGSleepTimerEndOfTrack: return isEpisode ? @"Spotify will pause at the end of this episode." : @"Spotify will pause at the end of this track.";
        case SGSleepTimerEndOfAlbum: return isPodcast ? @"Spotify will pause at the end of this show or playlist." : @"Spotify will pause at the end of this album or playlist.";
        case SGSleepTimerEndOfChapter: return @"Spotify will pause at the end of this chapter.";
        case SGSleepTimerAtTime: {
            NSInteger minutes = lround(SGSleepTimerEnd().timeIntervalSinceNow / 60);
            return [NSString stringWithFormat:@"Spotify will pause in %ld minutes.", (long)minutes];
        }
        default: return @"The sleep timer is off.";
    }
}

// A shortcut's action, LiveActivityShared.swift's SGShortcutNotification: done, and answered in `reply`
// with "said" or "failed"; left unanswered while the player has no track, which a launch in the background
// takes a moment to load, and the intent asks again.
static void runShortcut(NSString *action, NSMutableDictionary *reply) API_AVAILABLE(ios(17.0)) {
    id<SPTPlayer> player = songPlayer();
    NSString *title = player.state.track.trackTitle;
    if ([action hasPrefix:@"dj:"]) {
        SGVitrineDJShortcut([action substringFromIndex:3], reply);
        if (reply.count) SGLog(@"shortcut: dj -> %@", reply[@"failed"] ? @"failed" : @"done");   // no words of the request's
        return;
    } else if ([action hasPrefix:@"sing:"]) {
        NSString *mode = [action substringFromIndex:5];
        BOOL on = [mode isEqualToString:@"toggle"] ? !SGSingOn() : [mode isEqualToString:@"on"];
        NSString *missing = on ? SGSingMissing() : nil;
        if (missing) {
            reply[@"failed"] = missing;
        } else {
            if (on != SGSingOn()) SGSetSingOn(on);
            reply[@"said"] = on ? @"Karaoke is on." : @"Karaoke is off.";
        }
    } else if (!title.length) {
        SGLog(@"shortcut: %@ waits for the player", action);
        return;
    } else if ([action isEqualToString:@"like"]) {
        // The like reads the shared player state and the collection platform, which a launch in the background
        // can reach after the player has a track: only what is surely no track fails, the rest waits.
        NSString *uri = SGURIString(SGPlayerState().track.URI);
        if (SGLikePlayingTrack()) {
            reply[@"said"] = [NSString stringWithFormat:@"Added %@ to Liked Songs.", title];
        } else if (uri.length && ![uri hasPrefix:@"spotify:track:"]) {
            reply[@"failed"] = @"What's playing can't be added to Liked Songs.";
        } else {
            SGLog(@"shortcut: like waits for the player state and the collection platform");
            return;
        }
    } else {
        runAction(action);
        tick();
        reply[@"said"] = [action hasPrefix:@"timer:"] ? sleepTimerText() : @"";
    }
    SGLog(@"shortcut: %@ -> %@", action, reply);
}

API_AVAILABLE(ios(17.0))
@interface SGLiveActivityWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGLiveActivityWatcher
// A new track, a pause or play, the queue's shuffle: sent at once rather than at the next wake.
- (void)playerStateDidChange:(SPTPlayerState *)state {
    tickSoon();
}
// A seek, or a new speed, moves the lyrics' next change; a report where the song is where it was headed does not.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!sg_timer) return;
    // The queue or repeat moved, from CarPlay or another device: no change callback says so.
    if (![queueMark(state) isEqualToString:sg_armedQueue]) {
        tickSoon();
        return;
    }
    if (sg_armedMs < 0) return;
    double expected = sg_armedMs + (state.isPaused ? 0 : (CFAbsoluteTimeGetCurrent() - sg_armedAt) * 1000 * sg_armedSpeed);
    // As SGKaraokePositionMs reads it, from the state reported.
    double position = (state.isPaused ? state.positionAsOfTimestamp : state.position) * 1000;
    double speed = state.playbackSpeed > 0 ? state.playbackSpeed : 1;
    if (speed == sg_armedSpeed && fabs(position - expected) <= 500) return;
    // Buffering, the song stands still and every report strays: the tick when it plays again is enough.
    if ([state respondsToSelector:@selector(isBuffering)] && state.isBuffering) return;
    tickSoon();
}
@end

// Where an intent waits for its answer, nil for a post that is none of theirs: they post on main, with a string.
static NSMutableDictionary *replyIn(NSNotification *note) {
    id reply = note.userInfo[@"reply"];
    return NSThread.isMainThread && [note.object isKindOfClass:NSString.class] && [reply isKindOfClass:NSMutableDictionary.class] ? reply : nil;
}

BOOL SGLiveActivityOffInSettings(void) {
    if (@available(iOS 17.0, *)) return !SGLiveActivityBridge.canStart;
    return NO;
}

void SGSetLiveActivityEnabled(BOOL on) {
    if (@available(iOS 17.0, *)) {
        if (sg_timer) dispatch_source_cancel(sg_timer);
        sg_timer = nil;
        sg_shown = nil;
        sg_shownFields = nil;
        sg_lastStart = nil;
        sg_refusedAt = nil;
        sg_emptySince = nil;
        // A sleep timer runs on its own clock (SleepTimer.m) and stays set: the shortcut and the control set it
        // with the card off, and a card switched back on shows it from its first tick.
        if (!on) {
            [SGLiveActivityBridge end];
            SGLog(@"live activity: off");
            return;
        }
        static dispatch_once_t observing;
        dispatch_once(&observing, ^{
            static SGLiveActivityWatcher *watcher;
            watcher = [SGLiveActivityWatcher new];
            SGAddPlayerStateObserver(watcher);
            NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
            // A translation comes in between wakes: shown at once. It posts from other threads.
            [center addObserverForName:SGLyricsTranslationsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
                dispatch_async(dispatch_get_main_queue(), ^{ tickSoon(); });
            }];
            // A song with a speed of its own, whose bar runs at that one, and an output with a delay of its own.
            // And an episode's chapters, for the timer page.
            for (NSNotificationName name in @[SGPlayerSongSpeedDidChangeNotification, SGLyricsDelayDidChangeNotification, SGPodcastChaptersDidLoadNotification]) {
                [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { tickSoon(); }];
            }
            // The card's intents, answered as the shortcuts are (the %ctor): not while the player has no track.
            [center addObserverForName:@"SGLiveActivityPlay" object:nil queue:nil usingBlock:^(NSNotification *note) {
                NSMutableDictionary *reply = replyIn(note);
                if (reply && playQueued(note.object)) reply[@"said"] = @"";
            }];
            // The new state goes out at once rather than on the next tick, the card being slow enough to redraw.
            [center addObserverForName:@"SGLiveActivityAction" object:nil queue:nil usingBlock:^(NSNotification *note) {
                NSMutableDictionary *reply = replyIn(note);
                NSString *action = note.object;
                if (!reply || (![action hasPrefix:@"tab:"] && !songPlayer().state.track)) return;
                runAction(action);
                tick();
                reply[@"said"] = @"";
            }];
            // Swiped away while it plays, Spotify is told it is ending, and the card goes with it rather than
            // staying up frozen over other apps' activities. No queue, so the block runs before the notification
            // returns, and with it the process. Killed while suspended, Spotify is told nothing: the stale date
            // and the %ctor's cleanup cover that.
            for (NSNotificationName name in @[UIApplicationWillTerminateNotification, SGWillRestartNotification]) {
                [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                    SGLog(@"live activity: app ending");
                    [SGLiveActivityBridge endBeforeExit];
                }];
            }
        });
        sg_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(sg_timer, ^{ tick(); });
        dispatch_resume(sg_timer);
        arm(-1);
        SGLog(@"live activity: on");
    }
}

%ctor {
    if (@available(iOS 17.0, *)) {
        // It was the redesign's alone until it moved to Shared/; whoever had it on keeps it on.
        SGMigrateKey(SGKeyLiveActivityWas, SGKeyLiveActivity);
        SGMigrateKey(SGKeyLiveActivityViewWas, SGKeyLiveActivityView);
        BOOL on = SGFlag(SGKeyLiveActivity, NO);
        // From launch, card on or off, so a look that ends before the card is switched on still counts. Posted on
        // the main queue, so no queue: it is noted before the post returns.
        sg_lookEnded = [NSMutableSet set];
        [NSNotificationCenter.defaultCenter addObserverForName:SGKaraokeLinesKeptNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (![note.object isKindOfClass:NSString.class]) return;
            [sg_lookEnded addObject:note.object];
            // The playing track's lines come in between wakes: shown at once. Those looked up ahead wait.
            if ([note.object isEqualToString:SGKaraokePlayingTrack()]) tickSoon();
        }];
        // Answered inside the post, which the intent makes on the main thread, so the reply is there when it returns.
        [NSNotificationCenter.defaultCenter addObserverForName:@"SGShortcut" object:nil queue:nil usingBlock:^(NSNotification *note) {
            NSMutableDictionary *reply = replyIn(note);
            if (reply) runShortcut(note.object, reply);
        }];
        // One left from the launch before is ended: Spotify may have been killed under it, so it shows a moment
        // long gone. On, a fresh one starts once it is: until then the first ticks update the leftover, which is
        // harmless, an update after the end being ignored. A launch in the background (a play from AirPods,
        // CarPlay or the lock screen) keeps it, since no new one can start there, and the first tick updates it.
        // Off, it is ended only if one shows, so nothing is queued for the many who never turned it on.
        dispatch_async(dispatch_get_main_queue(), ^{
            if ((!on && SGLiveActivityBridge.mayBeLeft && SGLiveActivityBridge.isShowing) || (on && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground))
                [SGLiveActivityBridge end];
            if (on) SGSetLiveActivityEnabled(YES);
        });
    }
}
