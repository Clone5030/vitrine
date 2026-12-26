// AutoMix's side of Spotify: its settings, through the preferences object Shared/SpotifyPrefs captures, its product
// state, captured as Spotify makes it, and the probe.
#import "Core/SGCore.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGAccount.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "AutoMix.h"

@interface SPTCoreProductState : NSObject
- (NSString *)stringForKey:(NSString *)key;
@end

static __weak SPTCoreProductState *sg_productState;

// Made once per session, as the account is known. Its argument is the core's C++ object, not an Objective-C one.
%hook SPTCoreProductState
- (id)initWithCoreProductState:(void *)state {
    id made = %orig;
    sg_productState = made;
    return made;
}
%end

NSString *SGAccountAttribute(NSString *key) { return [sg_productState stringForKey:key]; }

BOOL SGTransitionSettingsRead(SGTransitionSettings *settings) {
    SPTPreferences *preferences = SGSpotifyPreferences();
    if (!preferences) return NO;
    *settings = (SGTransitionSettings){preferences.audioAutomix, preferences.audioCrossfade, preferences.audioCrossfadeTime};
    return YES;
}

BOOL SGTransitionSettingsKept(SGTransitionSettings *settings) {
    SGSpotifyReadBlends();
    SGSpotifyBlends kept = SGSpotifyKeptBlends();
    *settings = (SGTransitionSettings){kept.automix, kept.crossfade, kept.milliseconds};
    return kept.known;
}

BOOL SGTransitionSettingsWrite(SGTransitionSettings settings) {
    SPTPreferences *preferences = SGSpotifyPreferences();
    if (!preferences) return NO;
    // The time first: under Spoof Premium Crossfade.x turns crossfade on or off with it.
    preferences.audioCrossfadeTime = settings.milliseconds;
    preferences.audioCrossfade = settings.crossfade;
    preferences.audioAutomix = settings.automix;
    return YES;
}

static NSString *describe(SGTransitionSettings s) {
    return [NSString stringWithFormat:@"automix %d, crossfade %d, %ld ms", s.automix, s.crossfade, (long)s.milliseconds];
}

#pragma mark - the switch

// Spotify's own default. A stored time of 0 would blend nothing; Spotify's slider never stores one (at 0 it turns
// crossfade off and keeps the time), but another client or an older version might.
static const NSInteger kDefaultMilliseconds = 5000;

// Both styles keep crossfade on: Beat-matched falls back to the blend length on a song with no computed transition.
// Called only once the settings have been read, so the write cannot fail.
static void applyStyle(SGAutoMixStyle style, NSInteger milliseconds) {
    SGTransitionSettings s = {style == SGAutoMixBeatMatched, YES, milliseconds > 0 ? milliseconds : kDefaultMilliseconds};
    SGTransitionSettingsWrite(s);
    SGLog(@"automix: Spotify set to %@", describe(s));
}

static void startProbe(void);

// Any other number, from a settings file made by hand, is the default.
static SGAutoMixStyle storedStyle(void) {
    return SGInt(SGKeyAutoMixStyle, SGAutoMixBeatMatched) == SGAutoMixCrossfade ? SGAutoMixCrossfade : SGAutoMixBeatMatched;
}

// Where the settings of the account signed in are saved, nil while Spotify has not said which that is.
static NSString *savedKey(void) {
    NSString *account = SGAccount();
    if (!account) return nil;
    NSString *key = [SGKeyAutoMixSaved stringByAppendingFormat:@".%@", account];
    // Up to beta.26 they were saved for no account in particular.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *old = [defaults arrayForKey:SGKeyAutoMixSaved];
    if (old) {
        [defaults setObject:old forKey:key];
        [defaults removeObjectForKey:SGKeyAutoMixSaved];
    }
    return key;
}

static _Atomic BOOL sg_waitsForAccount;   // Spotify's settings were read before it said whose they are

void SGAutoMixApply(BOOL on) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = savedKey();
    SGTransitionSettings now;
    if (!SGTransitionSettingsRead(&now)) {
        SGLog(@"automix: Spotify's settings not read yet, applied once they are");
        return;
    }
    if (!key) {
        sg_waitsForAccount = YES;
        SGLog(@"automix: Spotify has not said which account is signed in yet, applied once it has");
        return;
    }
    NSArray<NSNumber *> *saved = [defaults arrayForKey:key];
    if (on) {
        if (saved.count != 3) {
            [defaults setObject:@[@(now.automix), @(now.crossfade), @(now.milliseconds)] forKey:key];
            SGLog(@"automix: on, Spotify was %@", describe(now));
        }
        applyStyle(storedStyle(), now.milliseconds);
        dispatch_async(dispatch_get_main_queue(), ^{ startProbe(); });
    } else if (saved.count == 3) {
        SGTransitionSettings before = {saved[0].boolValue, saved[1].boolValue, saved[2].integerValue};
        SGTransitionSettingsWrite(before);
        [defaults removeObjectForKey:key];
        SGLog(@"automix: off, Spotify back to %@", describe(before));
    }
}

// The saved array is there exactly while the switch has taken effect, so a mismatch is a switch flipped before
// Spotify's settings were read. Reapplying an applied switch would undo a change made since in Settings > Playback.
void SGAutoMixReconcile(void) {
    sg_waitsForAccount = YES;   // before the look: an account that comes just after it calls this again
    NSString *key = savedKey();
    if (!key) return;
    sg_waitsForAccount = NO;
    BOOL on = SGFlag(SGKeyAutoMix, NO);
    if (on != ([NSUserDefaults.standardUserDefaults arrayForKey:key].count == 3)) SGAutoMixApply(on);
}

SGAutoMixStyle SGAutoMixCurrentStyle(void) {
    SGTransitionSettings s;
    if (SGFlag(SGKeyAutoMix, NO) && SGTransitionSettingsKept(&s)) return s.automix ? SGAutoMixBeatMatched : SGAutoMixCrossfade;
    return storedStyle();
}

void SGAutoMixSetStyle(SGAutoMixStyle style) {
    SGSetInt(SGKeyAutoMixStyle, style);
    SGTransitionSettings s;
    if (SGFlag(SGKeyAutoMix, NO) && SGTransitionSettingsRead(&s)) applyStyle(style, s.milliseconds);
}

void SGAutoMixSetSeconds(NSInteger seconds) {
    SGTransitionSettings s;
    if (!SGTransitionSettingsRead(&s)) {
        SGLog(@"automix: Spotify's settings not read yet, %ld s not written", (long)seconds);
        return;
    }
    s.milliseconds = seconds * 1000;
    if (SGFlag(SGKeyAutoMix, NO)) s.crossfade = YES;
    SGTransitionSettingsWrite(s);
}

BOOL SGAutoMixAccountAllows(void) {
    if (SGHidden(SGKeyFakePremium)) return YES;
    NSString *type = [sg_productState stringForKey:@"type"];
    return !type || [type isEqualToString:@"premium"];
}

NSString *SGAutoMixSummary(void) {
    return SGFlag(SGKeyAutoMix, NO) ? @"On" : @"Off";
}

#pragma mark - the probe

static NSString *automixKeys(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return @"no track";
    NSDictionary *metadata = ((SPTPlayerTrack *)track).metadata;
    if (![metadata isKindOfClass:NSDictionary.class]) return @"no metadata";
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    for (NSString *key in [metadata.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (![key isKindOfClass:NSString.class] || !([key hasPrefix:@"automix."] || [key hasPrefix:@"md_"])) continue;
        NSString *value = [metadata[key] description];
        if (value.length > 160) value = [[value substringToIndex:160] stringByAppendingString:@"…"];
        [found addObject:[NSString stringWithFormat:@"%@=%@", key, value]];
    }
    return [NSString stringWithFormat:@"%lu keys, {%@}", (unsigned long)metadata.count, [found componentsJoinedByString:@", "]];
}

static NSString *trackLine(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return @"none";
    SPTPlayerTrack *t = track;
    NSDictionary *metadata = t.metadata;
    return [NSString stringWithFormat:@"%@ \"%@\" album \"%@\" provider %@, %@", SGURIString(t.URI), SGLogName(SGURIString(t.URI), t.trackTitle ?: metadata[@"title"]),
            SGLogName(SGURIString(t.URI), metadata[@"album_title"]), t.provider, automixKeys(t)];
}

// The previous state, kept from every report so the line can say how much of the old track was left at the change:
// about the blend length when the core overlapped them, about 0 when it did not.
@interface SGAutoMixProbe : NSObject <SGPlayerStateObserver>
@end

@implementation SGAutoMixProbe {
    NSString *_uri;
    NSUInteger _metadataCount;
    SPTPlayerState *_last;
}

static NSUInteger metadataCount(id track) {
    if (![track isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return 0;
    NSDictionary *metadata = ((SPTPlayerTrack *)track).metadata;
    return [metadata isKindOfClass:NSDictionary.class] ? metadata.count : 0;
}

- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (!SGFlag(SGKeyAutoMix, NO)) return;
    NSString *uri = SGURIString(state.track.URI);
    id next = state.future.firstObject;
    // Counted rather than formatted, since this runs on every report; a new count is metadata that came after its track.
    NSUInteger count = metadataCount(state.track) + metadataCount(next);
    if (uri && ![uri isEqualToString:_uri]) {
        SGSpotifyBlends blends = SGSpotifyKeptBlends();
        NSString *settings = blends.known ? [NSString stringWithFormat:@"automix %d, crossfade %d", blends.automix, blends.crossfade] : @"not read yet";
        double left = 0;
        if (_last) {
            // Where the old track stood at this report's time, not at now, which comes later.
            double elapsed = [state.timestamp timeIntervalSinceDate:_last.timestamp] * (_last.isPaused ? 0 : _last.playbackSpeed);
            left = MAX(0, _last.duration - (_last.positionAsOfTimestamp + elapsed));
        }
        SGLog(@"automix probe: change, %.2f s of the last track left; context %@; now %@; next %@; Spotify %@", left,
              SGURIString(state.contextURI), trackLine(state.track), trackLine(next), settings);
    } else if (uri && count != _metadataCount) {
        SGLog(@"automix probe: update; now %@; next %@", trackLine(state.track), trackLine(next));
    }
    _uri = uri;
    _metadataCount = count;
    _last = state;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
}

@end

static void startProbe(void) {
    static SGAutoMixProbe *probe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        probe = [SGAutoMixProbe new];
        SGAddPlayerStateObserver(probe);
    });
}

#pragma mark - driver

#if SG_DRIVER
#import "Diagnostics/Diagnostics.h"
// automix: Spotify's three settings and the product state; --automix, --crossfade and --ms write Spotify's.
NSDictionary *SGAutoMixProbeCommand(NSDictionary *p, NSString **error) {
    __block NSDictionary *result;
    dispatch_sync(dispatch_get_main_queue(), ^{
        SGTransitionSettings s;
        if (!SGTransitionSettingsRead(&s)) return;
        if (p[@"automix"]) s.automix = [p[@"automix"] boolValue];
        if (p[@"crossfade"]) s.crossfade = [p[@"crossfade"] boolValue];
        if (p[@"ms"]) s.milliseconds = [p[@"ms"] integerValue];
        if (p[@"automix"] || p[@"crossfade"] || p[@"ms"]) SGTransitionSettingsWrite(s);
        SGTransitionSettingsRead(&s);
        id next = SGPlayerState().future.firstObject;
        result = @{
            @"automix" : @(s.automix), @"crossfade" : @(s.crossfade), @"ms" : @(s.milliseconds),
            @"type" : [sg_productState stringForKey:@"type"] ?: @"unknown",
            @"catalogue" : [sg_productState stringForKey:@"catalogue"] ?: @"unknown",
            @"switch" : @(SGFlag(SGKeyAutoMix, NO)), @"style" : @(SGAutoMixCurrentStyle()),
            @"saved" : (savedKey() ? [NSUserDefaults.standardUserDefaults arrayForKey:savedKey()] : nil) ?: @[],
            @"allows" : @(SGAutoMixAccountAllows()),
            // Every metadata key of the playing track and the next, to look for what a transition carries.
            @"now" : SGPlayerState().track.metadata ?: @{},
            @"next" : ([next isKindOfClass:NSClassFromString(@"SPTPlayerTrack")] ? ((SPTPlayerTrack *)next).metadata : nil) ?: @{},
        };
    });
    if (!result) *error = @"Spotify's settings are not read yet";
    return result;
}
#endif

%ctor {
    %init;
    SGRequireClasses(@[@"SPTCoreProductState"]);
    if (SGFlag(SGKeyAutoMix, NO)) startProbe();
    [NSNotificationCenter.defaultCenter addObserverForName:SGAccountChanged object:nil queue:nil usingBlock:^(__unused NSNotification *note) {
        // Signed out, the settings read are the last account's; the next one's are read when it signs in (SpotifyPrefs.x).
        if (!SGAccount()) sg_waitsForAccount = NO;
        else if (sg_waitsForAccount) dispatch_async(SGSpotifyPreferencesQueue(), ^{ SGAutoMixReconcile(); });
    }];
}
