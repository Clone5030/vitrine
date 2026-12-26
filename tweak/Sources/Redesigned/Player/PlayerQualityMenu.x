// The menu of the streaming quality chip (PlayerQuality.x): the levels Spotify's own page has for the connection in use, and that
// page. A level is stored through Spotify's preferences object, as the page does; Spotify takes it up with the next song it streams.
// No call was found that loads the song playing again at another level, so for a higher one it is played again where it is (PlayerReplay.h).
#import <Network/Network.h>
#import "Core/SGCore.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Navigation/Links.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "Player.h"
#import "PlayerQuality.h"
#import "PlayerReplay.h"

@interface SPTDataSaverController : NSObject
- (BOOL)dataSaverIsActive;
@end

// Data Saver lowers the cellular quality and puts back what it found, so the page offers none meanwhile.
static __weak SPTDataSaverController *sg_dataSaver;

// Answers on SGSpotifyPreferencesQueue. The first path a monitor reports is the one there is.
static void askConnection(void (^answer)(BOOL cellular, BOOL online)) {
    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, SGSpotifyPreferencesQueue());
    __block BOOL answered = NO;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        if (answered) return;
        answered = YES;
        nw_path_monitor_cancel(monitor);
        answer(nw_path_uses_interface_type(path, nw_interface_type_cellular), nw_path_get_status(path) == nw_path_status_satisfied);
    });
    nw_path_monitor_start(monitor);
}

void SGRQualityWatchConnection(BOOL on, BOOL cellular) {
    static nw_path_monitor_t watch;   // main thread
    if (watch) nw_path_monitor_cancel(watch);
    watch = nil;
    if (!on) return;
    nw_path_monitor_t monitor = watch = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        if (nw_path_get_status(path) != nw_path_status_satisfied) SGRQualityWaitForNext();
        else if (nw_path_uses_interface_type(path, nw_interface_type_cellular) != cellular) SGRQualityForgetPick();
    });
    nw_path_monitor_start(monitor);
}

static BOOL sg_storing;   // on SGSpotifyPreferencesQueue

static void store(NSInteger setting, BOOL cellular, BOOL online) {
    dispatch_async(SGSpotifyPreferencesQueue(), ^{
        SPTPreferences *preferences = SGSpotifyPreferences();
        sg_storing = YES;
        if (cellular) preferences.audioPlayBitrate = setting;
        else preferences.audioPlayBitrateNonMetered = setting;
        sg_storing = NO;
        NSInteger kept = cellular ? preferences.audioPlayBitrate : preferences.audioPlayBitrateNonMetered;
        SGLog(@"redesign player: streaming quality on %@ picked %ld, stored %ld", cellular ? @"cellular" : @"Wi-Fi", (long)setting, (long)kept);
        // Without a network the song could not be loaded again.
        if (kept == setting && online) dispatch_async(dispatch_get_main_queue(), ^{ SGRQualityTakenUp(setting); });
    });
}

static UIMenu *section(NSString *title, NSArray<UIMenuElement *> *rows) {
    return [UIMenu menuWithTitle:title ?: @"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:rows];
}

static UIMenu *levels(NSInteger stored, BOOL cellular, BOOL online) {
    NSMutableArray<UIAction *> *rows = [NSMutableArray array];
    for (NSNumber *choice in SGRQualityChoices(SGAccountAttribute(@"audio-quality"), stored)) {
        NSInteger setting = choice.integerValue;
        UIAction *row = [UIAction actionWithTitle:SGL(SGRQualitySettingName(setting)) image:nil identifier:nil handler:^(__unused UIAction *action) {
            if (setting == stored) return;
            SGRQualityPicked(setting, cellular);
            store(setting, cellular, online);
        }];
        if (setting == stored) row.state = UIMenuElementStateOn;
        [rows addObject:row];
    }
    NSString *title = cellular ? SGL(@"Streaming quality on cellular") : SGL(@"Streaming quality on Wi-Fi");
    // Spotify's page says so of itself, and its core takes a cached file whose bitrate is no lower than the one wanted.
    NSString *when = online && !SGRReplayBlocked() ? SGL(@"Higher starts right away, lower with the next song. Downloaded songs stay as they are.")
                                                   : SGL(@"Applies from the next song, unless it is downloaded or saved in a higher quality");
    return section([NSString stringWithFormat:@"%@\n%@", title, when], rows);
}

// Spotify's own page, under why there are no levels over it.
static UIMenu *page(NSString *why) {
    UIAction *open = [UIAction actionWithTitle:SGL(@"Quality Settings") image:[UIImage systemImageNamed:@"gearshape"] identifier:nil
                                       handler:^(__unused UIAction *action) {
        SGOpenSpotifyURI([NSURL URLWithString:@"spotify:settings:quality"]);
    }];
    return section(why, @[open]);
}

void SGRQualityOffer(void (^answer)(NSArray<UIMenuElement *> *)) {
    if (SGRPlayerPlaysElsewhere()) {
        answer(@[page(SGL(@"Playing on another device"))]);
        return;
    }
    BOOL saving = [sg_dataSaver dataSaverIsActive];
    askConnection(^(BOOL cellular, BOOL online) {
        BOOL held = cellular && saving;
        SPTPreferences *preferences = held ? nil : SGSpotifyPreferences();
        NSInteger stored = cellular ? preferences.audioPlayBitrate : preferences.audioPlayBitrateNonMetered;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (preferences) answer(@[levels(stored, cellular, online), page(nil)]);
            else answer(@[page(held ? SGL(@"Data Saver is on") : nil)]);
        });
    });
}

UIMenu *SGRQualityMenu(void) {
    // Read each time it opens: Spotify's page, Data Saver and the connection change it too.
    return [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
        SGRQualityOffer(^(NSArray<UIMenuElement *> *rows) {
            SGLog(@"redesign player: the quality menu has its rows");
            done(rows);
        });
    }]]];
}

%hook SPTDataSaverController
- (id)initWithPreferences:(id)preferences localSettings:(id)settings automaticDataSaverController:(id)automatic localOverrideEnabled:(BOOL)local dynamicDataSaverStreamQualityEnabled:(BOOL)dynamic {
    id made = %orig;
    sg_dataSaver = made;
    return made;
}
%end

static void stored(NSInteger setting, BOOL cellular) {
    if (sg_storing) return;   // the menu knows; one of the page's in that moment is lost, and only the chip's text with it
    dispatch_async(dispatch_get_main_queue(), ^{ SGRQualityStored(setting, cellular); });
}

// Spotify's page changes them too.
%hook _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation
- (void)setAudioPlayBitrate:(NSInteger)level {
    %orig;
    stored(level, YES);
}
- (void)setAudioPlayBitrateNonMetered:(NSInteger)level {
    %orig;
    stored(level, NO);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"SPTDataSaverController"]);
}
