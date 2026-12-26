// The menu of the streaming quality chip (PlayerQuality.x): the levels Spotify's own page has for the connection in use, and that
// page. A level is stored through Spotify's preferences object, as the page does; Spotify takes it up with the next song it streams.
#import <Network/Network.h>
#import "Core/SGCore.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/Navigation/Links.h"
#import "Shared/SpotifyPrefs/SpotifyPrefs.h"
#import "Player.h"
#import "PlayerQuality.h"

@interface SPTDataSaverController : NSObject
- (BOOL)dataSaverIsActive;
@end

// Data Saver lowers the cellular quality and puts back what it found, so the page offers none meanwhile.
static __weak SPTDataSaverController *sg_dataSaver;

// Answers on SGSpotifyPreferencesQueue. The first path a monitor reports is the one there is.
static void askConnection(void (^answer)(BOOL cellular)) {
    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, SGSpotifyPreferencesQueue());
    __block BOOL answered = NO;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        if (answered) return;
        answered = YES;
        nw_path_monitor_cancel(monitor);
        answer(nw_path_uses_interface_type(path, nw_interface_type_cellular));
    });
    nw_path_monitor_start(monitor);
}

static void store(NSInteger setting, BOOL cellular) {
    dispatch_async(SGSpotifyPreferencesQueue(), ^{
        SPTPreferences *preferences = SGSpotifyPreferences();
        if (cellular) preferences.audioPlayBitrate = setting;
        else preferences.audioPlayBitrateNonMetered = setting;
        SGLog(@"redesign player: streaming quality on %@ set to %ld", cellular ? @"cellular" : @"Wi-Fi", (long)setting);
    });
}

static UIMenu *section(NSString *title, NSArray<UIMenuElement *> *rows) {
    return [UIMenu menuWithTitle:title ?: @"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:rows];
}

static UIMenu *levels(NSInteger stored, BOOL cellular) {
    NSMutableArray<UIAction *> *rows = [NSMutableArray array];
    for (NSNumber *choice in SGRQualityChoices(SGAccountAttribute(@"audio-quality"), stored)) {
        NSInteger setting = choice.integerValue;
        UIAction *row = [UIAction actionWithTitle:SGL(SGRQualitySettingName(setting)) image:nil identifier:nil handler:^(__unused UIAction *action) {
            if (setting != stored) store(setting, cellular);
        }];
        if (setting == stored) row.state = UIMenuElementStateOn;
        [rows addObject:row];
    }
    NSString *title = cellular ? SGL(@"Streaming quality on cellular") : SGL(@"Streaming quality on Wi-Fi");
    // Spotify's page says so of itself: a quality changes on the next track.
    return section([NSString stringWithFormat:@"%@\n%@", title, SGL(@"Applies from the next song")], rows);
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
    askConnection(^(BOOL cellular) {
        BOOL held = cellular && saving;
        SPTPreferences *preferences = held ? nil : SGSpotifyPreferences();
        NSInteger stored = cellular ? preferences.audioPlayBitrate : preferences.audioPlayBitrateNonMetered;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (preferences) answer(@[levels(stored, cellular), page(nil)]);
            else answer(@[page(held ? SGL(@"Data Saver is on") : nil)]);
        });
    });
}

UIMenu *SGRQualityMenu(void) {
    // Read each time it opens: Spotify's page, Data Saver and the connection change it too.
    return [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
        SGRQualityOffer(done);
    }]]];
}

%hook SPTDataSaverController
- (id)initWithPreferences:(id)preferences localSettings:(id)settings automaticDataSaverController:(id)automatic localOverrideEnabled:(BOOL)local dynamicDataSaverStreamQualityEnabled:(BOOL)dynamic {
    id made = %orig;
    sg_dataSaver = made;
    return made;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"SPTDataSaverController"]);
}
