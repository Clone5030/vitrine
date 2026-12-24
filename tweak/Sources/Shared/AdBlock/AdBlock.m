#import "Core/SGCore.h"
#import "AdBlock.h"

#pragma mark - flags

// Both lists are EeveeSpotify's, kept to the flags this Spotify has.
static NSString *const adFlags[] = {
    @"ios-feature-adonappopen.enabled",
    @"ios-feature-adonappopen.cta_card_enabled",
    @"ios-nowplaying-scroll-impl.unified_leavebehind_npv_scroll_music_enabled",
    @"ios-nowplaying-scroll-impl.unified_leavebehind_npv_scroll_podcast_enabled",
    @"ios-feature-embeddedplaylist.use_unified_leavebehind_fetch",
    @"ios-adsnowplaying-embeddednpv-impl.foreground_enabled",
    @"ios-adsnowplaying-embeddednpv-impl.music_track_change_enabled",
    @"ios-adsnowplaying-embeddednpv-impl.enable_ads_on_podcast",
    @"ios-feature-adsbase.enable_ads_connect_state_observer",
    @"ios-feature-adsbase.enable_minimal_preroll_management",
    @"ios-feature-adsnowplayingui.embedded_npv_video_show_with_canvas",
    @"ios-feature-adssponsoredcontext.sponsored_playlist_v2_enabled",
    @"ios-feature-adssponsoredcontext.sponsored_context_mismatch_aderror_enabled",
    @"ios-feature-adssponsoredcontextnpbattachment.sponsored_npb_slot_fetch_enabled",
    @"ios-feature-nowplaying.keep_fullscreen_during_video_ads",   // 9.1.94's
    // 9.2.2's, all off by default.
    @"ios-feature-instreamads.enable_podcast_creator_sponsorship_npv",
    @"ios-feature-instreamads.enable_podcast_sponsorship_static_cta_title",
    @"ios-adsplatform-elementimpl.enpv_display_v2_enabled",
};

static NSString *const upsellFlags[] = {
    @"ios-feature-shuffletoggleupsell.is_enabled_pt2",
    @"ios-feature-shuffletoggleupsell.linear_upsell_new_style_experiment_enabled",
    @"ios-feature-shuffletoggleupsell.play_modes_upsell_new_style_experiment_enabled",
    @"ios-feature-nowplaying-modes.video_first_shuffle_upsell_enabled",
    @"ios-jam-freeusershuffleupsellsheetpage-impl.free_user_shuffle_upsell_sheet_enabled",
    @"ios-jam-freeuserskipupsellpage-impl.free_user_skip_upsell_sheet_enabled",
    @"ios-jam-freehostedjamsupsell-impl.free_hosted_jams_upsell_enabled",
    @"ios-reinventfree-contextualupsellpremiumpromo-impl.is_promo_cta_enabled",
    @"ios-reinventfree-contextualupsellpremiumpromo-impl.show_time_cap_upsell_with_premium_badge",
    @"ios-reinventfree-controllerui-impl.enable_video_time_cap_upsell",
    @"ios-reinventfree-controllerui-impl.enable_video_time_cap_upsell_on_search",
    @"ios-reinventfree-timecappivot-impl.music_video_upsell_enabled",
    @"ios-settings-mediaqualitypageplugin-impl.is_gbb_upsell_enabled",
    @"ios-settings-mediaqualitypageplugin-impl.should_show_pigeon_upsell",
    @"ios-system-listeningparties.preview_ended_upsell_enabled",
    // Ours, checked against 9.1.78, 9.1.88 and 9.1.90.
    @"ios-feature-nowplaying-modes.video_first_skip_limit_upsell",
    @"ios-feature-premium-destination-badge.badge_enabled",
    @"ios-account-common.premium_plans_entry_point_row_enabled",
    @"ios-account-common.premium_referrals_settings_item_enabled",
    // 9.1.94's, all off by default.
    @"ios-reinventfree-contextualupsellpremiumpromo-impl.is_promo_checkout_link_enabled",
    @"ios-reinventfree-controllerui-impl.route_search_upsell_to_track_selected",
    @"ios-reinventfree-timecapupsellpage-impl.track_selected_artwork_enabled",
    @"ios-nowplaying-scroll-impl.membership_upsell_banner_in_about_card_enabled",
    @"ios-settings-rootpage-impl.use_compact_upsell",
    @"ios-premiumvalue.enable_premium_value",
    // 9.2.2's, all off by default.
    @"ios-premiumvalue.enable_premium_value_search",
    @"ios-reinventfree-timecapupsellpage-impl.migrate_skip_next_upsell",
    @"ios-feature-freeondemand.migrate_download_upsell",
};

// More of what Hide ads sets, by value: the ad features off, their guards and Skip buttons pinned on, and the
// ad cards' timings pushed past use. Each key, type and value was checked against 9.1.88's and 9.1.90's flag
// tables. canvas_skeleton_enabled and podcast_like_check_enabled are 9.1.90's. Enums are left alone: the table
// does not name their values.
static NSDictionary<NSString *, NSNumber *> *adValues(void) {
    static NSDictionary *values;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        values = @{
            @"ios-adsnowplaying-embeddednpv-impl.embedded_ad_html_element_enabled": @NO,
            @"ios-adsnowplaying-embeddednpv-impl.reopen_refresh_enabled": @NO,
            @"ios-adsnowplaying-embeddednpv-impl.canvas_skeleton_enabled": @NO,
            // 9.2.2's ad survey card in the player, on by default there.
            @"ios-adsnowplaying-embeddednpv-impl.embedded_ad_survey_element_enabled": @NO,
            @"ios-feature-adonappopen.core_fetch_enabled": @NO,
            @"ios-home-evopage-impl.video_brand_ads_tagline_and_logo_enabled": @NO,
            @"ios-jam-adsdisclaimersheetpage-impl.ads_disclaimer_sheet_enabled": @NO,
            @"ios-reinventfree-adunlockeligibility-impl.ad_unlocked_on_demand_enabled": @NO,
            @"ios-adsplatform-elementimpl.display_ad_prevent_dismiss_on_iawb_present": @NO,
            @"ios-adsnowplaying-embeddednpv-impl.car_connection_check_enabled": @YES,
            @"ios-adsnowplaying-embeddednpv-impl.podcast_like_check_enabled": @YES,
            @"ios-adsnowplaying-embeddednpv-impl.prevent_duplicate_element_setup": @YES,
            @"ios-feature-adonappopen.skip_button_enabled": @YES,
            @"ios-feature-nowplayingbar.show_skip_button_during_skippable_ads": @YES,
            // The table's largest delay: a card waits nearly three hours to show.
            @"ios-adsnowplaying-embeddednpv-impl.render_delay_ms": @9999999,
            @"ios-adsnowplaying-embeddednpv-impl.canvas_render_delay_ms": @9999999,
            @"ios-feature-adonappopen.skippable_ad_delay_ms": @0,
            @"ios-feature-adonappopen.cached_ad_expiration_period_seconds": @0,
            @"ios-feature-adonappopen.background_refresh_frequency_seconds": @INT32_MAX,
        };
    });
    return values;
}

static BOOL listed(NSString *key, NSString *const list[], size_t count) {
    for (size_t i = 0; i < count; i++) {
        if ([key isEqualToString:list[i]]) return YES;
    }
    return NO;
}

// The switches that force flags off, one bit each, so the forcer below can read them once.
enum { kAds = 1, kVideos = 2, kUpsells = 4 };

static unsigned switchesNow(void) {
    return (SGHidden(SGKeyHideAds) ? kAds : 0) | (SGHidden(SGKeyHideSearchVideos) ? kVideos : 0)
         | (SGHidden(SGKeyHideUpsells) ? kUpsells : 0);
}

// Asked for every flag Spotify reads: a set lookup each, not a pass over the lists.
static NSNumber *forcedValue(NSString *key, unsigned on) {
    static NSSet<NSString *> *ads, *upsells;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ads = [NSSet setWithObjects:adFlags count:sizeof(adFlags) / sizeof(adFlags[0])];
        upsells = [NSSet setWithObjects:upsellFlags count:sizeof(upsellFlags) / sizeof(upsellFlags[0])];
    });
    if (on & kAds) {
        if ([ads containsObject:key]) return @NO;
        NSNumber *value = adValues()[key];
        if (value) return value;
    }
    if ((on & kVideos) && [key isEqualToString:@"ios-feature-search.video_carousel_section_enabled"]) return @NO;
    return (on & kUpsells) && [upsells containsObject:key] ? @NO : nil;
}

NSNumber *SGAdBlockForcedFlag(NSString *key) {
    return forcedValue(key, switchesNow());
}

// After an override from the All flags page, and locking the rows that would turn the same flag off.
// Spotify asks for every flag it has as it starts, so the running app's answer reads the switches once
// rather than four defaults lookups a flag (harness/launch); the rows read them as they are stored now.
__attribute__((constructor)) static void registerForcer(void) {
    SGRegisterFlagForcer(NO, ^id(NSString *key) {
        static unsigned atLaunch;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ atLaunch = switchesNow(); });
        return atLaunch ? forcedValue(key, atLaunch) : nil;
    }, ^id(NSString *key) { return SGAdBlockForcedFlag(key); });
}

#pragma mark - counters

static NSString *const kCounts = @"spotifyglass.adblock.counts";
static NSString *const labels[] = {
    @"Ad services", @"Upsell services", @"Popups", @"Page components", @"Feed sections", @"Requests", @"Config rewrites",
};
static NSMutableDictionary<NSString *, NSNumber *> *sg_counts;
static BOOL sg_unsaved;   // stops or checks counted since the counts were last written
static CFAbsoluteTime sg_savedAt;

// Made once per label: the hooks count on every request and page component.
static NSString *checkedKey(NSString *label) {
    static NSDictionary<NSString *, NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, NSString *> *made = [NSMutableDictionary dictionary];
        for (NSString *each in SGAdBlockLabels()) made[each] = [each stringByAppendingString:@" checked"];
        keys = made;
    });
    return keys[label];
}

// The kinds whose hooks count what they look at. The services are stubs Spotify loads, with nothing to look at.
static NSString *const checkedLabels[] = {@"Popups", @"Page components", @"Feed sections", @"Requests", @"Config rewrites"};

static BOOL countsChecks(NSString *label) {
    return listed(label, checkedLabels, sizeof(checkedLabels) / sizeof(checkedLabels[0]));
}

// Counting happens on whichever thread the hook ran on, the page reads on the main one.
static NSMutableDictionary<NSString *, NSNumber *> *countsLocked(void) {
    if (!sg_counts) {
        sg_counts = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kCounts] mutableCopy] ?: [NSMutableDictionary dictionary];
        // Counts kept before checks were counted start again, so "stopped of checked" counts both from one moment.
        if (sg_counts.count && !sg_counts[checkedKey(@"Requests")]) {
            [sg_counts removeAllObjects];
            sg_counts[checkedKey(@"Requests")] = @0;
            SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:sg_counts forKey:kCounts]; });
        }
    }
    return sg_counts;
}

// Counted in memory, as a stop can come several times a second, and written when Spotify leaves the screen
// and at most every 30 s while counting goes on, so a kill in the background (no notification comes) loses
// half a minute at most. Called under the lock.
static void saveLocked(BOOL now) {
    if (!sg_unsaved || (!now && CFAbsoluteTimeGetCurrent() - sg_savedAt < 30)) return;
    SGPrefsWriteUnmemoized(^{ [NSUserDefaults.standardUserDefaults setObject:countsLocked() forKey:kCounts]; });
    sg_unsaved = NO;
    sg_savedAt = CFAbsoluteTimeGetCurrent();
}

void SGAdBlockCountOne(NSString *label) {
    @synchronized (kCounts) {
        NSMutableDictionary<NSString *, NSNumber *> *counts = countsLocked();
        counts[label] = @(counts[label].unsignedIntegerValue + 1);
        sg_unsaved = YES;
        saveLocked(NO);
    }
}

void SGAdBlockSawOne(NSString *label) {
    @synchronized (kCounts) {
        NSMutableDictionary<NSString *, NSNumber *> *counts = countsLocked();
        NSString *key = checkedKey(label);
        counts[key] = @(counts[key].unsignedIntegerValue + 1);
        sg_unsaved = YES;
        saveLocked(NO);
    }
}

void SGAdBlockAddCounts(NSString *label, NSUInteger seen, NSUInteger stopped) {
    if (!seen && !stopped) return;
    @synchronized (kCounts) {
        NSMutableDictionary<NSString *, NSNumber *> *counts = countsLocked();
        if (seen) {
            NSString *key = checkedKey(label);
            counts[key] = @(counts[key].unsignedIntegerValue + seen);
        }
        if (stopped) {
            counts[label] = @(counts[label].unsignedIntegerValue + stopped);
        }
        sg_unsaved = YES;
        saveLocked(NO);
    }
}

NSUInteger SGAdBlockChecked(NSString *label) {
    @synchronized (kCounts) {
        return countsChecks(label) ? countsLocked()[checkedKey(label)].unsignedIntegerValue : NSNotFound;
    }
}

__attribute__((constructor)) static void saveChecksOnLeaving(void) {
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification, SGWillRestartNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            @synchronized (kCounts) { saveLocked(YES); }
        }];
    }
}

NSArray<NSString *> *SGAdBlockLabels(void) {
    return [NSArray arrayWithObjects:labels count:sizeof(labels) / sizeof(labels[0])];
}

NSUInteger SGAdBlockCount(NSString *label) {
    @synchronized (kCounts) {
        NSDictionary<NSString *, NSNumber *> *counts = countsLocked();
        if (label) return counts[label].unsignedIntegerValue;
        NSUInteger total = 0;
        for (NSString *each in SGAdBlockLabels()) total += counts[each].unsignedIntegerValue;
        return total;
    }
}

void SGResetAdBlock(void) {
    @synchronized (kCounts) {
        sg_counts = [NSMutableDictionary dictionary];
        sg_unsaved = NO;
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kCounts];
    }
}
