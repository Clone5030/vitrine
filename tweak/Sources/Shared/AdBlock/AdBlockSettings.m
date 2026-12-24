#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "AdBlock.h"
#import "Shared/Flags/Flags.h"
#import "Shared/Player/PlayerSettings.h"
#import "Shared/Privacy/Privacy.h"
#import "Shared/SponsorBlock/SGSponsorBlock.h"

NSString *const SGFakePremiumWarning = @"This is the part of EeveeSpotify Spotify's takedown went after, and it has not been tested here. It can end in a forced logout or worse for the account. A Premium account gains nothing from it.";

// Every switch here forces a flag Spotify ships on to off, so the titles name the blocking: on stops
// the thing, off is Spotify's own value. Hide ads and Hide Premium offers already force the first two
// sections off, which locks those rows.
static UIViewController *adFlagsPage(void) {
    return [[SGModPage alloc] initWithTitle:@"Ad and offer flags" intro:SGRestartNote sections:SGKnownFlags(@[
        SGNotedSection(@"Ads", @[
            SGKillRow(@"Block the ad when the app opens", @"ios-feature-adonappopen.enabled"),
            SGFormerly(SGKillRow(@"Block the opening ad's card", @"ios-feature-adonappopen.cta_card_enabled"), @"Block its CTA card"),
        ], @"Locked while Hide ads is on."),
        SGNotedSection(@"Offers", @[
            SGFormerly(SGKillRow(@"Hide the shuffle toggle offer", @"ios-feature-shuffletoggleupsell.is_enabled_pt2"), @"Hide the shuffle toggle upsell"),
            SGFormerly(SGKillRow(@"Hide the shuffle offer in the video player", @"ios-feature-nowplaying-modes.video_first_shuffle_upsell_enabled"), @"Hide the shuffle upsell in the video player"),
        ], @"Locked while Hide Premium offers is on."),
        SGSection(@"Reduce interventions", @[
            SGFlagRow(@"Reduce interventions", @"ios-messaging-reduceinterventions-impl.enabled"),
        ]),
        SGSection(@"Tooltips", @[
            SGKillRow(@"Hide the smart shuffle helper", @"ios-messaging-reduceinterventions-impl.enable_message_smart_shuffle_helper_tooltip"),
            SGKillRow(@"Hide the data saver tip", @"ios-feature-nowplayingbar.data_saver_tooltip"),
            SGFormerly(SGKillRow(@"Hide the player suggestions offer", @"ios-messaging-reduceinterventions-impl.enable_message_reinvent_free_n_p_v_suggestions_upsell"), @"Hide the player suggestions upsell"),
            SGKillRow(@"Hide the AI playlist creation tip", @"ios-messaging-reduceinterventions-impl.enable_message_your_library_ai_playlist_creation_tooltip"),
            SGKillRow(@"Hide the watch feed explorer tip", @"ios-messaging-reduceinterventions-impl.enable_message_watch_feed_entity_explorer_tooltip"),
            SGKillRow(@"Hide the account switching tip", @"ios-messaging-reduceinterventions-impl.enable_message_account_switching_tooltip"),
            SGKillRow(@"Hide the concert notifications tip", @"ios-messaging-reduceinterventions-impl.enable_message_live_events_concert_notifications_tooltip"),
            SGKillRow(@"Hide the live event tip", @"ios-messaging-reduceinterventions-impl.enable_message_live_events_event_entity_safe_tooltip"),
            SGKillRow(@"Hide the live event venue tip", @"ios-messaging-reduceinterventions-impl.enable_message_live_events_event_entity_venuename_header_tooltip"),
            SGKillRow(@"Hide the Puffin nudge", @"ios-messaging-reduceinterventions-impl.enable_message_puffin_nudge_end_optimization"),
        ]),
    ]) footer:nil];
}

// What the ads and privacy switches have stopped, on a page of its own so the counters bury no setting.
static UIViewController *blockedPage(void) {
    NSMutableArray<SGModRow *> *counts = [NSMutableArray array];
    for (NSString *label in SGAdBlockLabels()) {
        // The counts are stored under the label, so only what the row says follows the switch's name.
        NSString *name = [label isEqualToString:@"Upsell services"] ? @"Offer services" : [label isEqualToString:@"Config rewrites"] ? @"Ad settings changed" : label;
        SGModRow *row = SGStatRow(name, ^NSString *{
            NSUInteger checked = SGAdBlockChecked(label);
            return checked == NSNotFound ? @(SGAdBlockCount(label)).stringValue
                : [NSString stringWithFormat:SGL(@"%lu of %lu"), (unsigned long)SGAdBlockCount(label), (unsigned long)checked];
        });
        [counts addObject:name != label ? SGFormerly(row, label) : row];
    }
    [counts addObject:SGStatRow(@"Total", ^NSString *{
        return @(SGAdBlockCount(nil)).stringValue;
    })];
    __block __weak SGModPage *weakPage;
    [counts addObject:SGEraseRow(@"Reset the counters", nil, ^{
        SGAskToErase(SGL(@"Reset the counters?"), SGL(@"They start again from 0."), SGL(@"Reset"), ^{
            SGResetAdBlock();
            [weakPage readValues];
        });
    })];
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Blocked so far" intro:nil sections:@[
        SGNotedSection(@"Ads blocked so far", counts,
                       @"\"3 of 214\" is 3 stopped of 214 checked. 0 of 0 means Spotify never asked, so that part does nothing on this version."),
        SGPrivacyCountersSection(^{ [weakPage readValues]; }),
    ] footer:nil];
    weakPage = page;
    return page;
}

UIViewController *SGAdsSettingsPage(void) {
    SGModRow *fakePremium = SGOptionRow(@"Spoof Premium", nil, SGKeyFakePremium);
    fakePremium.warning = SGFakePremiumWarning;

    // The redesign's Search keeps only its category cards, so the video carousel switch is the native look's.
    NSMutableArray<SGModRow *> *ads = [NSMutableArray arrayWithObjects:
        SGWithSymbol(SGOptionRow(@"Hide ads", nil, SGKeyHideAds), @"speaker.slash"),
        SGFormerly(SGWithSymbol(SGOptionRow(@"Hide Premium offers", nil, SGKeyHideUpsells), @"hand.raised"), @"Hide upsells"), nil];
    if (!SGRedesignedUIStored()) [ads addObject:SGWithSymbol(SGOptionRow(@"Hide the video carousel in Search", nil, SGKeyHideSearchVideos), @"play.rectangle.on.rectangle")];
    [ads addObject:SGFormerly(SGWithSymbol(SGIndexedPageRow(@"Ad and offer flags", ^UIViewController *{ return adFlagsPage(); }), @"flag"), @"Ad and upsell flags")];

    return [[SGModPage alloc] initWithTitle:@"Premium, ads & privacy" intro:SGRestartNote sections:@[
        SGNotedSection(@"Ads", ads, @"To block audio ads between songs, also turn on Spoof Premium."),
        SGNotedSection(@"Premium", @[
            SGWithSymbol(fakePremium, @"crown"),
        ], @"Free accounts only."),
        SGPrivacySection(),
        SGSection(nil, @[SGWithSymbol(SGIndexedPageRow(@"Blocked so far", ^UIViewController *{ return blockedPage(); }), @"number")]),
    ] footer:nil];
}

// Episodes only: skipping what SponsorBlock's users marked, the silences, and the step back after a pause.
UIViewController *SGPodcastsSettingsPage(void) {
    SGModRow *sponsorBlock = SGWithSymbol(SGOptionRow(@"SponsorBlock", @"Skip sponsored segments and filler in episodes",
                                                      SGKeySponsorBlockEnabled), @"shield.lefthalf.filled");
    sponsorBlock.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };
    SGModRow *settings = SGWithSymbol(SGIndexedPageRow(@"SponsorBlock settings", ^UIViewController *{ return SGSponsorBlockSettingsPage(); }), @"slider.horizontal.3");
    settings.value = ^NSString *{ return SGSponsorBlockSummary(); };
    settings.waitsOn = SGKeySponsorBlockEnabled;
    return [[SGModPage alloc] initWithTitle:@"Podcasts" intro:nil sections:@[
        SGNotedSection(nil, @[sponsorBlock, SGFormerly(settings, @"Categories & behavior")], @"Skips segments submitted to sponsor.ajay.app."),
        SGTrimSilenceSection(),
        SGEpisodeStepSection(),
    ] footer:nil];
}
