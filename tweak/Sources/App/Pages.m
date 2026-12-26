#import "Core/SGCore.h"
#import "Shared/AppIcon/AppIcon.h"
#import "SGFontPreview.h"
#import "Shared/Fonts/Fonts.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "Redesigned/Player/Player.h"
#import "Settings/SGModPage.h"
#import "Settings/SGMotion.h"
#import "Settings/SGPageStyle.h"
#import "Pages.h"
#import "RedesignHelp.h"
#import "Native/Home/Home.h"
#import "Redesigned/Home/Home.h"
#import "Shared/Flags/Flags.h"
#import "Shared/ArtistBlock/ArtistBlock.h"
#import "Shared/Gestures/Gestures.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsPiP/LyricsPiP.h"
#import "Shared/LyricsMeanings/Meanings.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Sing/Sing.h"
#import "Native/Appearance/Appearance.h"
#import "Native/Navbar/Navbar.h"
#import "Native/NowPlayingBar/NowPlayingBar.h"
#import "Native/Player/NowPlaying.h"
#import "Shared/LiveActivity/LiveActivity.h"
#import "Shared/Lossless/SGLossless.h"
#import "Shared/VitrineDJ/SGDJMatches.h"
#import "Shared/VitrineDJ/VitrineDJ.h"
#import "Redesigned/Lyrics/LyricsText.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRAccentSwatches.h"
#import "Redesigned/Kit/SGRGlassLook.h"
#import "Redesigned/Kit/SGRMiniatures.h"

// Edited at each release: the main page's rows that wear "New", and the release this list ships in. That is
// the version after the one in version.txt at the time of editing, since Release Please bumps version.txt
// only when its release PR merges. A list for another version marks nothing.
#define SGSettingsNewVersion @"1.0.0-beta.20"
#define SGSettingsNewPages @[@"Player", @"Lyrics"]
static NSString *const kNewSeenKey = @"spotifyglass.settingsNewSeen";
static NSString *const kNewSeenVersionKey = @"spotifyglass.settingsNewSeenVersion";
BOOL SGSettingsPageIsNew(NSString *title) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return [SGSettingsNewVersion isEqualToString:@(SG_VERSION)]
        && [[defaults stringForKey:kNewSeenVersionKey] isEqualToString:SGSettingsNewVersion]
        && [SGSettingsNewPages containsObject:title] && ![[defaults arrayForKey:kNewSeenKey] containsObject:title];
}
void SGSettingsPageOpened(NSString *title) {
    if (!SGSettingsPageIsNew(title)) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:[([defaults arrayForKey:kNewSeenKey] ?: @[]) arrayByAddingObject:title] forKey:kNewSeenKey];
}
void SGSettingsNewVersionStarted(BOOL updated) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([[defaults stringForKey:kNewSeenVersionKey] isEqualToString:SGSettingsNewVersion]) return;
    [defaults setObject:SGSettingsNewVersion forKey:kNewSeenVersionKey];
    [defaults setObject:updated ? @[] : SGSettingsNewPages forKey:kNewSeenKey];
}
static void lookWillChange(void) {
    SGRestartWillChange(SGKeyRedesign, ^id { return @(SGRedesignedUIStored()); });
}

// Below iOS 26 the redesign also needs SGKeyRedesignUntested (Core/SGUIMode.h): whoever calls this has
// shown the warning. Turning it off takes that back, so turning it on again warns again.
void SGSetRedesignedUI(BOOL on) {
    lookWillChange();
    SGSetEnabled(SGKeyRedesign, on);
    SGSetEnabled(SGKeyRedesignUntested, on && !SGRedesignAvailable());
}

NSString *SGRedesignUntestedWarning(void) {
    return [NSString stringWithFormat:SGL(@"The redesign is built on iOS 26's Liquid Glass. iOS %@ draws a blur in its place, and nobody has tested the redesign there: pages can be laid out wrongly, and Spotify can freeze as it starts. If Spotify does not start with it, the next launch goes back to Spotify's look."),
            UIDevice.currentDevice.systemVersion];
}

// Below iOS 26 the switch stores the warning's key, not the look's: it is on only once the warning has
// been accepted, which restarts Spotify at once, so the switch never reads on for a look that is not coming.
static SGModRow *untestedRow(void) {
    lookWillChange();   // read here: the switch writes its own key before SGSetRedesignedUI is called
    SGModRow *row = SGOptionRow(@"Redesigned UI", [NSString stringWithFormat:SGL(@"Untested on iOS %@"), UIDevice.currentDevice.systemVersion], SGKeyRedesignUntested);
    row.glows = YES;
    row.help = ^{ SGShowRedesignHelp(); };
    row.searchTerms = SGRedesignHelpTerms();
    row.changed = ^(BOOL on) {
        if (!on) {
            SGSetRedesignedUI(NO);
            return;
        }
        SGSetEnabled(SGKeyRedesignUntested, NO);   // the page reloads to off; the warning's button turns it on
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Turn On the Redesign?")
            message:[NSString stringWithFormat:SGL(@"%@\n\nSpotify restarts to turn it on."), SGRedesignUntestedWarning()]
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Turn On and Restart") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            SGSetRedesignedUI(YES);
            SGRestartSpotify();
        }]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    };
    return SGWithTile(SGAppliesAtOnce(row), @"sparkles", SGColorRGB(SGLookTile));
}

SGModRow *SGRedesignedUIRow(void) {
    if (!SGRedesignAvailable()) return untestedRow();
    SGModRow *redesign = SGOptionRow(@"Redesigned UI", nil, SGKeyRedesign);
    redesign.glows = YES;
    redesign.help = ^{ SGShowRedesignHelp(); };
    redesign.searchTerms = SGRedesignHelpTerms();
    redesign.changed = ^(BOOL on) { SGSetRedesignedUI(on); };
    return SGNeedsRestart(SGWithTile(redesign, @"sparkles", SGColorRGB(SGLookTile)));
}

// The motion that speed changes took away, for those who want it back. Native draws the scrolling label only on Karaoke's
// card, where a paused song never stopped it, and has no download ring.
static SGModSection *motionSection(void) {
    BOOL redesigned = SGRedesignedUIStored();
    SGModRow *titles = SGOptionRow(@"Keep long titles scrolling", redesigned ? @"Over and over, even while a song is paused. Uses more battery"
                                                                            : @"On the Karaoke card, over and over. Uses more battery", SGKeyMotionTitles);
    titles.info = redesigned ? @"When this is off, a title that does not fit scrolls twice and then rests. It stands still while the song is paused."
                             : @"When this is off, a title that does not fit scrolls twice and then rests.";
    titles.searchTerms = @[@"Marquee", @"Song title", @"Artist name", @"Scrolling text", @"Mini player", @"Battery"];
    SGModRow *rainbow = SGOptionRow(@"Keep the rainbow turning", @"Around the Redesigned UI switch. Uses more battery while it shows", SGKeyMotionRainbow);
    rainbow.searchTerms = @[@"Redesigned UI", @"Glow", @"Animation", @"Colors", @"Battery"];
    SGModRow *lowPower = SGOptionRow(@"Keep moving in Low Power Mode", redesigned ? @"Long titles, the rainbow and waiting downloads. Uses more battery"
                                                                                 : @"Long titles and the rainbow. Uses more battery", SGKeyMotionLowPower);
    lowPower.info = @"They move as they do without Low Power Mode. Animated covers and moving backgrounds still stand still.";
    lowPower.searchTerms = @[@"Battery saver", @"Low Power", @"Animation", @"Download", @"Long titles"];
    return SGNotedSection(@"Motion", @[SGMotionRow(titles), SGMotionRow(rainbow), SGMotionRow(lowPower)], @"Reduce Motion stops all of these.");
}

// The stored look's own rows, then the Font card, the app icon, the AI badges and Motion, which work under either look on any iOS.
// Redesigned UI itself leads Mod Settings' main page.
UIViewController *SGAppearancePage(void) {
    NSMutableArray<SGModSection *> *sections = [@[
        SGSection(nil, SGRedesignedUIStored() ? SGRAppearanceRows() : SGNativeAppearanceRows()),
    ] mutableCopy];
    SGModSection *glass = SGRedesignedUIStored() ? SGRGlassSection() : nil;
    if (glass) [sections addObject:glass];
    [sections addObject:SGAppFontSection([SGFontPreview new])];
    SGModRow *icon = SGAppIconRow();
    if (icon) [sections addObject:SGSection(nil, @[icon])];
    [sections addObject:SGSection(nil, @[SGRWithLooks(SGAIBadgesRow(), SGRMiniatureArtists, SGRMiniatureAIBadge)])];
    [sections addObject:motionSection()];
    return [[SGModPage alloc] initWithTitle:@"Appearance" intro:SGRestartNote sections:sections footer:nil];
}

UIViewController *SGNavbarPage(void) {
    return SGRedesignedUIStored() ? SGRNavbarSettingsPage() : SGNavbarSettingsPage();
}

// Pronunciation, romanized lines, furigana, translation, word sweeping and line meanings exist only in the redesign's lyrics view.
static UIViewController *lyricsPage(void) {
    BOOL redesigned = SGRedesignedUIStored();
    NSArray<SGModRow *> *lockScreen = @[SGLockScreenLyricsRow(), SGLockScreenArtistInTitleRow(), SGLockScreenTranslationRow()];
    SGModRow *sing = SGIndexedPageRow(@"Karaoke", ^UIViewController *{ return SGSingSettingsPage(); });
    sing.value = ^NSString *{ return SGSingSummary(); };
    NSMutableArray<SGModRow *> *first = [NSMutableArray arrayWithObject:SGWithTile(sing, @"music.mic", UIColor.systemRedColor)];
    // In Spotify's own look with nothing on that gets the lyrics, the window has none and is offered nowhere.
    if (SGKaraokeRuns()) [first addObject:SGWithTile(SGLyricsPiPSettingsRow(), @"pip", UIColor.systemTealColor)];
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObjects:
                                                SGSection(nil, first),
                                                SGLyricsSourcesSection(redesigned), nil];
    if (!redesigned) [sections insertObject:SGSection(nil, @[SGGlassLyricsRow()]) atIndex:1];
    SGModSection *timing = SGNotedSection(@"Timing", SGLyricsDelayRows(),
        @"Shows lyrics later, for Bluetooth headphones that play behind them. A custom delay replaces the general one whenever that output plays.");
    if (redesigned) {
        [sections addObjectsFromArray:@[
            SGSection(@"Display", @[SGRLyricsTextSizesRow(), SGLyricsWordTimingRow(), SGLyricsRomanisedRow(), SGLyricsRomanisedReplaceRow(), SGLyricsFuriganaRow(),
                SGLyricsRhymesRow(),
                SGOptionRow(@"Show backing vocals on cue", @"Backing vocals come in as they are sung, then go", SGRKeyLyricsBackingOnCue)]),
            SGSection(@"While the lyrics are open", @[SGRLyricsHideRow(),
                SGOptionRow(@"Keep lyrics open", @"Leave the lyrics open when the player minimizes", SGRKeyLyricsKeepOnMinimize),
                SGSwitchRow(@"Keep screen on", @"While the lyrics are open and a song plays", SGRKeyLyricsKeepAwake)]),
            timing,
            SGNotedSection(@"Translation", [[[@[SGLyricsTranslationLanguageRow(), SGTranslateEverySongRow()] arrayByAddingObjectsFromArray:SGOnDeviceTranslatorRows()]
                                          arrayByAddingObjectsFromArray:SGAITranslatorRows()] arrayByAddingObject:SGSavedTranslationsRow()],
                @"Translate on iPhone and Apple Intelligence need no key. Every other translator uses your own, set in Vitrine settings under API keys."),
            SGSection(nil, @[SGLyricsMeaningsRow()]),
        ]];
    } else {
        [sections addObject:timing];
    }
    [sections addObject:SGSection(@"Lock screen", lockScreen)];
    // The redesign's page leads with its lyrics playing in the look the page sets, and that look's presets.
    if (redesigned) return SGRLyricsSettingsPage(@"Lyrics", sections);
    return [[SGModPage alloc] initWithTitle:@"Lyrics" intro:SGRestartNote sections:sections footer:nil];
}

UIViewController *SGLyricsSettingsPage(void) {
    return lyricsPage();
}

// The keys the user brings, in one place: the translators' (the redesign's lyrics), an AI's for them and Vitrine DJ, and
// Spicy Lyrics'.
UIViewController *SGAPIKeysPage(void) {
    NSMutableArray<SGModSection *> *sections = [SGAIKeySections(SGRedesignedUIStored()) mutableCopy];
    [sections addObject:SGSection(@"Lyrics", @[SGSpicyLyricsKeyRow()])];
    [sections addObject:SGNotedSection(nil, @[SGAITimeoutRow()], @"How long an AI or a translator may take to answer.")];
    return [[SGModPage alloc] initWithTitle:@"API keys"
        intro:@"Your own keys, for lyrics and Vitrine DJ. They stay in this iPhone's Keychain, and a settings backup leaves them out."
        sections:sections footer:nil];
}

// The fade before a sleep timer pauses: the Live Activity's, the shortcut's and Spotify's own from the player's menu. Seen
// working from iOS 17 on only.
static SGModSection *sleepTimerSection(void) {
    NSArray<NSString *> *fades = SGSleepTimerFadeNames();
    SGModRow *fade = SGMenuRow(@"Fade out", fades, ^NSString *{ return fades[(NSUInteger)SGSleepTimerFadeChoice()]; },
                               ^(NSInteger index) { SGSetInt(SGKeySleepTimerFade, index); });
    fade.visible = ^BOOL { if (@available(iOS 17.0, *)) return YES; return NO; };
    return SGNotedSection(@"Sleep timer", @[fade],
        @"How long the sound fades before a sleep timer pauses Spotify: the one set from the Timer tab, the Sleep Timer shortcut or Control Center, and Spotify's own from the player's ⋯ menu.");
}

UIViewController *SGPlayerSettingsPage(void) {
    SGModRow *blocked = SGPageRow(@"Blocked artists & songs", ^UIViewController *{ return SGArtistBlockSettingsPage(); });
    blocked.searchAliases = @[@"Block artist", @"Unblock artist", @"Block song", @"Unblock song"];
    blocked.value = ^NSString *{
        // The switch is the artists' alone: songs are skipped without it.
        NSUInteger songs = SGBlockedSongs().count;
        if (!SGFlag(SGKeyArtistBlock, NO)) return songs ? @(songs).stringValue : @"Off";
        return @(SGBlockedArtists().count + songs).stringValue;
    };
    BOOL native = !SGRedesignedUIStored();

    // AirPods gestures, the lock screen widget and Vibrations have rows of their own on Mod Settings' main page.
    SGModRow *tabTaps = SGPageRow(@"Double tap and hold", ^UIViewController *{
        return native ? SGTapActionsSettingsPage(SGNavbarShownTabs(), ^{ SGRefreshTabBar(); })
                      : SGTapActionsSettingsPage(SGRNavbarShownTabs(), ^{ SGRRefreshTabBar(); });
    });
    tabTaps.subtitle = @"On the tabs and the mini player";
    SGModSection *taps = SGSection(nil, @[
        SGWithTile(SGFormerly(SGIndexedPageRow(@"Double tap the player", ^UIViewController *{ return SGGesturesSettingsPage(); }), @"Gestures"), @"hand.tap", UIColor.systemBlueColor),
        SGWithTile(tabTaps, @"hand.tap.fill", UIColor.systemBlueColor),
        SGWithTile(blocked, @"person.crop.circle.badge.xmark", UIColor.systemRedColor),
    ]);
    SGModRow *remember = SGSwitchRow(@"Remember Speed & Pitch", @"Keeps them when Spotify restarts", SGKeyRememberSpeedPitch);
    remember.changed = ^(BOOL on) { SGPlayerRememberSpeedPitchChanged(on); };
    SGModSection *speed = SGSection(nil, @[SGWithTile(SGAppliesAtOnce(remember), @"speedometer", UIColor.systemOrangeColor)]);
    SGModSection *pip = SGSection(nil, @[
        SGWithTile(SGAppliesAtOnce(SGSwitchRow(@"Picture in Picture", @"A video keeps playing in a small window when you leave Spotify", SGKeyPictureInPicture)), @"pip", UIColor.systemTealColor),
    ]);
    // Switch to video is the same chip of Spotify's player under either look.
    SGModRow *video = SGNeedsRestart(SGShownRow(@"Switch to video", @"The chip over the title of a song with a music video", SGKeyHideVideoSwitch));
    // Spotify's own, under either look: a tap on the cover opens it full screen, where it turns a little with the phone.
    SGModRow *tilt = SGAppliesAtOnce(SGFormerly(SGShownRow(@"Tap the cover for full screen", @"Not while Double tap the player is on", SGKeyHideFullScreenCover), @"Full screen cover"));
    SGModRow *files = SGNeedsRestart(SGOptionRow(@"Lossless files", @"Your own FLACs in place of Spotify's stream", SGKeyLossless));
    files.info = @"A file plays when its title and length match the song "
       @"and its sound matches what Spotify plays, from about 4 s after the song starts or you seek. Spotify still "
       @"streams its own copy, at its lowest quality while the next song has a file. Karaoke, Stage once it changes "
       @"the song, and speeds other than 1x keep Spotify's sound.";
    SGModSection *lossless = SGNotedSection(@"Lossless", @[files], @"Put FLAC or ALAC files in Files › Spotify › Lossless.");

    // The redesign's page leads with a card of its player and the background's control, the background's
    // rows and the controls among these. The mini player's settings are on Tab bar & mini player.
    if (!native) return SGRPlayerSettingsPage(@[speed, sleepTimerSection()],
        SGSection(@"On the player", @[SGNeedsRestart(SGShownRow(@"Shuffle", nil, SGRKeyPlayerHideShuffle)),
                                      SGNeedsRestart(SGShownRow(@"Repeat", nil, SGRKeyPlayerHideRepeat)), video, tilt]),
        @[taps, pip, lossless]);
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObjects:speed, sleepTimerSection(), taps, SGSection(nil, @[
        SGWithTile(SGIndexedPageRow(@"Queue & devices", ^UIViewController *{ return SGQueueSettingsPage(); }), @"text.line.first.and.arrowtriangle.forward", UIColor.systemIndigoColor),
    ]), nil];
    // The native look's own parts, Shuffle and Repeat among them, have their own keys and come before the shared two.
    [sections addObjectsFromArray:SGNativePlayerScreenSections(@[SGWithPartSymbol(video, @"play.rectangle"),
                                                                    SGWithPartSymbol(tilt, @"arrow.up.left.and.arrow.down.right")])];
    [sections addObjectsFromArray:@[pip, lossless]];
    return [[SGModPage alloc] initWithTitle:@"Player" intro:SGRestartNote sections:sections footer:nil];
}

// Keep each existing preference key and default; this only moves its editor.
UIViewController *SGDJSettingsPage(void) {
    NSMutableArray *home = [NSMutableArray array];
    if (SGRedesignedUIStored()) [home addObject:SGShownRow(@"DJ card", nil, SGRKeyHomeHideDJ)];
    else [home addObjectsFromArray:@[
        SGShownRow(@"DJ card", nil, SGHideHomeDJ),
        SGShownFlagRow(@"DJ button", @"ios-home-evopage-impl.idj_show_dj_button"),
        SGShownFlagRow(@"DJ beta badge", @"ios-home-evopage-impl.dj_mdc_beta_badge_enabled"),
    ]];
    NSMutableArray *sections = [NSMutableArray arrayWithObject:SGVitrineDJSettingsSection()];
    [sections addObjectsFromArray:SGDJMatchSettingsSections()];
    [sections addObjectsFromArray:@[SGDJSettingsSection(), SGSection(@"On Home", home)]];
    SGModSection *labs = SGDJLabsSection();
    if (labs) [sections addObject:labs];
    return [[SGModPage alloc] initWithTitle:@"DJ" intro:SGRestartNote sections:sections footer:nil];
}
