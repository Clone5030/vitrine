// Spotify's preferences object: made on Spotify's core thread at launch, and read only when Settings > Playback
// opens, so its getters are too late to capture it. Captured in every launch, since AutoMix's switch takes effect
// without a restart.
#import "Core/SGCore.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Lossless/LosslessQuality.h"
#import "Shared/Lossless/SGLossless.h"
#import "SpotifyPrefs.h"

static __weak SPTPreferences *sg_preferences, *sg_loaded;

SPTPreferences *SGSpotifyPreferences(void) {
    SPTPreferences *preferences = sg_preferences;
    // The playback speed is the user's one setting that is never 0, so it tells the settings loaded from not yet.
    if (preferences && preferences != sg_loaded && preferences.playbackSpeed > 0) sg_loaded = preferences;
    return preferences == sg_loaded ? preferences : nil;
}

dispatch_queue_t SGSpotifyPreferencesQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("spotifyglass.preferences", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    return queue;
}

static SGSpotifyBlends sg_blends;   // main thread

SGSpotifyBlends SGSpotifyKeptBlends(void) { return sg_blends; }

void SGSpotifyReadBlends(void) {
    dispatch_async(SGSpotifyPreferencesQueue(), ^{
        SPTPreferences *preferences = SGSpotifyPreferences();
        if (!preferences) return;
        SGSpotifyBlends blends = {YES, preferences.audioAutomix, preferences.audioCrossfade, preferences.audioCrossfadeTime};
        dispatch_async(dispatch_get_main_queue(), ^{ sg_blends = blends; });
    });
}

// On the queue. Every half second until the user's settings are in, then what a switch left to do when they were not.
static void reconcileWhenLoaded(void) {
    if (!sg_preferences) return;
    if (!SGSpotifyPreferences()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), SGSpotifyPreferencesQueue(), ^{ reconcileWhenLoaded(); });
        return;
    }
    SGLog(@"spotify prefs: the user's settings are in");
    SGSpotifyReadBlends();
    // Lowered when Spotify last quit, and lossless is off now: nothing else would put it back.
    if (!SGHidden(SGKeyLossless)) SGLosslessLowerQuality(NO);
    dispatch_async(dispatch_get_main_queue(), ^{ SGAutoMixReconcile(); });   // it reads them only when its switch was flipped before
}

%hook _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation
- (id)initWithScheduler:(id)scheduler {
    id made = %orig;
    sg_preferences = made;
    dispatch_async(dispatch_get_main_queue(), ^{
        sg_blends = (SGSpotifyBlends){0};   // another account's
        dispatch_async(SGSpotifyPreferencesQueue(), ^{ reconcileWhenLoaded(); });
    });
    return made;
}
// The mod's own pages show what was picked at once.
- (void)setAudioAutomix:(BOOL)on {
    %orig;
    if (NSThread.isMainThread) sg_blends.automix = on;
    SGSpotifyReadBlends();
}
- (void)setAudioCrossfade:(BOOL)on {
    %orig;
    if (NSThread.isMainThread) sg_blends.crossfade = on;
    SGSpotifyReadBlends();
}
- (void)setAudioCrossfadeTime:(NSInteger)milliseconds {
    %orig;
    if (NSThread.isMainThread) sg_blends.milliseconds = milliseconds;
    SGSpotifyReadBlends();
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation"]);
}
