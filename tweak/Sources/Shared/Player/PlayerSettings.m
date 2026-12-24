// The player's settings that do not depend on the look: the lock screen widget's flags.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "PlayerSettings.h"
#import "DJQueue.h"
#import "EpisodeStep.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/SponsorBlock/SGSponsorBlock.h"

// Widget first: the line in place of the artist (on the Lyrics page too, the same switch) and Like and dislike,
// the one lock screen control a song gets, which the Artwork section's star takes the place of
// (Shared/AnimatedArtwork/LockScreenStar.x locks the flag off). Spotify's flags for podcasts, audiobooks and its
// own lock screen artwork stay on the All flags page: the Artwork section is the mod's.
UIViewController *SGLockScreenWidgetPage(void) {
    SGModRow *likes = SGFlagRow(@"Like and dislike buttons", @"ios-feature-lockscreen.like_dislike_enabled");
    SGModRow *video = SGFormerly(SGShownRow(@"“Video available” label", @"Spotify's label for a song or episode with a video", SGKeyHideLockScreenVideoLabel), @"Video available");
    // The star is there from iOS 26 on, so nothing locks the buttons below it.
    NSString *note = nil;
    if (@available(iOS 26.0, *)) note = @"Like and dislike buttons are off while Star button switches artwork and lyrics is on: the star takes their place.";
    return [[SGModPage alloc] initWithTitle:@"Lock screen" intro:SGRestartNote sections:@[
        SGNotedSection(@"Player", @[SGLockScreenLyricsRow(), SGLockScreenArtistInTitleRow(), SGLockScreenTranslationRow(), likes, video], note),
        SGSection(@"Artwork", SGLockScreenMotionRows()),
    ] footer:nil];
}

SGModSection *SGTrimSilenceSection(void) {
    SGModRow *trim = SGWithSymbol(SGAppliesAtOnce(SGOptionRow(@"Trim silence", @"Shorten long pauses in podcasts and audiobooks", SGKeyTrimSilence)), @"waveform");
    trim.changed = ^(BOOL on) { SGTrimSilenceChanged(); };
    SGModRow *saved = SGWithSymbol(SGStatRow(@"Time saved", ^NSString *{
        return SGFormattedTimeSaved([NSUserDefaults.standardUserDefaults doubleForKey:SGKeyTrimSilenceSaved]);
    }), @"clock");
    saved.waitsOn = SGKeyTrimSilence;
    return SGNotedSection(nil, @[trim, saved], @"A short pause always stays. Does nothing for music, while Karaoke or Stage is on, or on another device.");
}

SGModSection *SGEpisodeStepSection(void) {
    SGModRow *step = SGWithSymbol(SGAppliesAtOnce(SGSwitchRow(@"Rewind after a pause", @"Start podcasts and audiobooks a few seconds earlier", SGKeyEpisodeStep)), @"gobackward");
    return SGNotedSection(nil, @[step], @"Goes back 5 seconds after a 5-minute pause, 10 after an hour and 15 after six hours. Never for songs. If a sleep timer stopped an episode, Vitrine always offers to go back to where you set the timer, even with this off.");
}

SGModSection *SGDJSettingsSection(void) {
    // The two switches start on. The mode choice waits on the button, which waits on the queue, so it reads
    // dimmed while either is off and a tap on it points at the switch to turn on.
    SGModRow *queue = SGSwitchRow(@"DJ queue", @"Show the DJ's upcoming tracks in the queue", SGKeyDJQueue);
    SGModRow *button = SGSwitchRow(@"Next DJ Set button", @"Show Next DJ Set beside Edit in the DJ queue", SGKeyDJQueuePickButton);
    button.waitsOn = SGKeyDJQueue;
    button.appliesAtOnce = YES;
    SGModRow *action = SGPickRow(@"Next DJ Set action", @"Choose what the queue button does", SGKeyDJQueueSetMode,
                                @[@"Skip to next DJ segment", @"Let DJ pick (request)"], SGDJQueueSetModeSkip);
    action.waitsOn = SGKeyDJQueuePickButton;
    action.appliesAtOnce = YES;
    action.choiceNotes = @[@"Skip the remaining tracks and start the next DJ segment without sending a request.",
                           @"Ask DJ for another set using one neutral English suggested request."];
    action.info = @"By default, Next DJ Set skips to the next DJ segment without a request. Let DJ pick (request) instead sends one neutral English suggestion: "
                  @"“Surprise me with a new mix based on my taste.” It waits for a new set before changing your queue order.";
    return SGNotedSection(@"Spotify's DJ", @[queue, button, action], @"Reorder or remove the DJ's upcoming songs in the queue.");
}
