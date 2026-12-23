// Trim silence: long pauses in podcasts and audiobooks play shorter, under either look, off until switched on. When it
// runs is decided here; the sound is SGTrimSilence.m's, in the chain of SpeedPitch.x.
//
// Spotify's own flag for this, ios-playbackcontrol-playbackspeed-impl.enable_trim_silence, does nothing on 9.1.78, 9.1.90
// and 9.2.10: its value is stored and never read (binaries, 2026-12-22). So the mod does it.
//
// Audiobook chapters play as spotify:episode: too. A video's sound is its own player's and never comes through the
// chain, and neither does anything while another device plays, so both are left alone by themselves.
//
// What is left out moves the position with no report from Spotify. The own clock of SpeedPitch.x has it at once; those
// who only listen to reports (SponsorBlock, the Live Activity, the sleep timer) are told once a second when it did, and
// the lock screen, which runs a clock of its own, each time it would be kLockScreenOff behind.
#import "Core/SGCore.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/Sing/Sing.h"
#import "NowPlayingExtras.h"
#import "PlayerSettings.h"
#import "PlayerState.h"
#import "SpeedPitch.h"

static const double kLockScreenOff = 2;
// After Spotify reports that it is buffering.
static const double kRestAfterStall = 60;
// Buffering this soon after a seek or a new episode is its loading, not a stall.
static const double kLoads = 5;

static NSTimer *sg_timer;
static double sg_told, sg_toldLockScreen;   // of SGPlayerSilenceLeftOut
static double sg_unsaved;                   // listening time, not yet under SGKeyTrimSilenceSaved
static const double kSaveAt = 5;
static CFAbsoluteTime sg_restUntil, sg_loadsSince;

static BOOL isPlayingEpisode(SPTPlayerState *state) {
    return state.isPlaying && !state.isPaused && [SGURIString(state.track.URI) hasPrefix:@"spotify:episode:"];
}

static void save(void) {
    if (sg_unsaved <= 0) return;
    double saved = [NSUserDefaults.standardUserDefaults doubleForKey:SGKeyTrimSilenceSaved] + sg_unsaved;
    sg_unsaved = 0;
    SGPrefsWriteUnmemoized(^{
        [NSUserDefaults.standardUserDefaults setDouble:saved forKey:SGKeyTrimSilenceSaved];
    });
}

static void tell(void) {
    double leftOut = SGPlayerSilenceLeftOut(), more = leftOut - sg_told;
    if (more <= 0) return;
    sg_told = leftOut;
    sg_unsaved += more / SGPlayerSpeed();
    if (sg_unsaved >= kSaveAt) save();
    SGReportPlayerStateAgain();
    if (leftOut - sg_toldLockScreen < kLockScreenOff) return;
    sg_toldLockScreen = leftOut;
    SGNowPlayingSetElapsed(SGPlayerState().position);
}

static void update(void) {
    SPTPlayerState *state = SGPlayerState();
    BOOL on = SGFlag(SGKeyTrimSilence, NO) && isPlayingEpisode(state);
    // Paused, it stays as it is, with what it holds.
    if (on || !state.isPaused) SGPlayerSetTrimsSilence(on && !SGSingRuns() && !SGLosslessPlaying() && CFAbsoluteTimeGetCurrent() >= sg_restUntil);
    if (!on) {
        [sg_timer invalidate];
        sg_timer = nil;
        save();
    } else if (!sg_timer) {
        sg_timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
            tell();
            update();
        }];
        sg_timer.tolerance = 0.1;
        // Common modes: a finger that scrolls does not hold it up.
        [NSRunLoop.mainRunLoop addTimer:sg_timer forMode:NSRunLoopCommonModes];
    }
}

void SGTrimSilenceChanged(void) {
    update();
}

@interface SGTrimSilenceObserver : NSObject <SGPlayerStateObserver>
@end

@implementation SGTrimSilenceObserver
- (void)playerStateDidChange:(SPTPlayerState *)state {
    update();
}
- (void)playerStateDidReport:(SPTPlayerState *)state {
    static NSString *episode;
    NSString *uri = SGURIString(state.track.URI);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (![uri isEqualToString:episode]) sg_loadsSince = now;
    episode = uri;
    if (now - sg_loadsSince < kLoads) return;
    if (!sg_timer || !isPlayingEpisode(state) || ![state respondsToSelector:@selector(isBuffering)] || !state.isBuffering) return;
    sg_restUntil = now + kRestAfterStall;
    SGLog(@"trim silence: rests for %.0f s, Spotify is buffering", kRestAfterStall);
    update();
}
@end

%hook SPTEsperantoPlayer
- (id)seekTo:(double)position relative:(long long)relative options:(id)options creatorTimestampPositionMs:(double)creator {
    sg_loadsSince = CFAbsoluteTimeGetCurrent();
    return %orig;
}
%end

%ctor {
    %init;
    dispatch_async(dispatch_get_main_queue(), ^{
        static SGTrimSilenceObserver *observer;   // held weakly
        SGAddPlayerStateObserver(observer = [SGTrimSilenceObserver new]);
        update();
    });
}
