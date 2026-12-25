// Ported from EeveeSpotify Reincarnated (GPL-3.0) and Spot-SponsorBlock-Extension.

#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGSponsorBlock.h"
#import "SGSponsorBlockAPI.h"
#import "SGSponsorBlockOverlay.h"
#import "SGSponsorBlockContribute.h"

typedef struct {
    __unsafe_unretained NSString *key;
    __unsafe_unretained NSString *rowTitle;
    __unsafe_unretained NSString *toastName;
    SGSponsorBlockBehavior defaultBehavior;
    NSInteger defaultRGB;
} SGCategorySpec;

static const SGCategorySpec kCategories[] = {
    { @"sponsor",          @"Sponsor",               @"Sponsor",              SGSponsorBlockBehaviorSkip,   0x00D400 },
    { @"selfpromo",        @"Unpaid/Self Promotion", @"Self-promotion",       SGSponsorBlockBehaviorSkip,   0xFFFF00 },
    { @"interaction",      @"Interaction Reminder",  @"Interaction reminder", SGSponsorBlockBehaviorSkip,   0xCC00FF },
    { @"intro",            @"Intermission/Intro",    @"Intro",                SGSponsorBlockBehaviorPrompt, 0x00FFFF },
    { @"outro",            @"Outro/Credits",         @"Outro",                SGSponsorBlockBehaviorPrompt, 0x0202ED },
    { @"preview",          @"Preview/Recap",         @"Preview",              SGSponsorBlockBehaviorOff,    0x008FD6 },
    { @"hook",             @"Hook/Greetings",        @"Hook",                 SGSponsorBlockBehaviorOff,    0x008F87 },
    { @"filler",           @"Tangent/Filler",        @"Filler",               SGSponsorBlockBehaviorOff,    0x7300FF },
    { @"exclusive_access", @"Exclusive Access",      @"Exclusive access",     SGSponsorBlockBehaviorOff,    0x008A5C },
};

static const size_t kCategoryCount = sizeof(kCategories) / sizeof(kCategories[0]);

static const SGCategorySpec *specForCategory(NSString *category) {
    if ([category isEqualToString:@"exclusive"]) category = @"exclusive_access";
    for (size_t i = 0; i < kCategoryCount; i++) {
        if ([kCategories[i].key isEqualToString:category]) return &kCategories[i];
    }
    return NULL;
}

static NSInteger colorToRGB(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat white = 0;
        if ([color getWhite:&white alpha:&a]) {
            r = g = b = white;
        }
    }
    NSInteger ir = (NSInteger)round(fmax(0.0, fmin(1.0, r)) * 255.0);
    NSInteger ig = (NSInteger)round(fmax(0.0, fmin(1.0, g)) * 255.0);
    NSInteger ib = (NSInteger)round(fmax(0.0, fmin(1.0, b)) * 255.0);
    return (ir << 16) | (ig << 8) | ib;
}

NSArray<NSString *> *SGSponsorBlockAllCategories(void) {
    static NSArray<NSString *> *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSString *> *list = [NSMutableArray arrayWithCapacity:kCategoryCount];
        for (size_t i = 0; i < kCategoryCount; i++) [list addObject:kCategories[i].key];
        all = [list copy];
    });
    return all;
}

UIColor *SGSponsorBlockCategoryColor(NSString *category) {
    if ([category isEqualToString:@"exclusive"]) category = @"exclusive_access";
    NSString *prefKey = [@"spotifyglass.sponsorblock.color." stringByAppendingString:category];
    NSInteger stored = SGInt(prefKey, -1);
    if (stored >= 0 && stored <= 0xFFFFFF) {
        return SGColorRGB(stored);
    }
    const SGCategorySpec *spec = specForCategory(category);
    return SGColorRGB(spec ? spec->defaultRGB : 0x00D400);
}

void SGSetSponsorBlockCategoryColor(NSString *category, NSInteger rgb) {
    if ([category isEqualToString:@"exclusive"]) category = @"exclusive_access";
    NSString *prefKey = [@"spotifyglass.sponsorblock.color." stringByAppendingString:category];
    SGSetInt(prefKey, rgb);
    SGSponsorBlockPreferencesDidChange();
}

void SGResetSponsorBlockCategoryColors(void) {
    for (size_t i = 0; i < kCategoryCount; i++) {
        NSString *prefKey = [@"spotifyglass.sponsorblock.color." stringByAppendingString:kCategories[i].key];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:prefKey];
    }
    SGPrefsChanged();
    SGSponsorBlockPreferencesDidChange();
}

NSString *SGSponsorBlockCategoryDisplayName(NSString *category) {
    const SGCategorySpec *spec = specForCategory(category);
    return spec ? spec->toastName : @"Sponsor";
}

SGSponsorBlockBehavior SGSponsorBlockCategoryBehavior(NSString *category) {
    const SGCategorySpec *spec = specForCategory(category);
    NSString *prefKey = [@"spotifyglass.sponsorblock.behavior." stringByAppendingString:spec ? spec->key : category];
    NSInteger val = SGInt(prefKey, -1);
    if (val >= 0 && val <= 3) return (SGSponsorBlockBehavior)val;
    return spec ? spec->defaultBehavior : SGSponsorBlockBehaviorOff;
}

void SGSetSponsorBlockCategoryBehavior(NSString *category, SGSponsorBlockBehavior behavior) {
    const SGCategorySpec *spec = specForCategory(category);
    NSString *prefKey = [@"spotifyglass.sponsorblock.behavior." stringByAppendingString:spec ? spec->key : category];
    SGSetInt(prefKey, behavior);
    SGSponsorBlockPreferencesDidChange();
}

void SGResetSponsorBlockCategoriesToDefaults(void) {
    for (size_t i = 0; i < kCategoryCount; i++) {
        NSString *prefKey = [@"spotifyglass.sponsorblock.behavior." stringByAppendingString:kCategories[i].key];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:prefKey];
    }
    SGResetSponsorBlockCategoryColors();
}

static NSInteger segmentIndexForBehavior(SGSponsorBlockBehavior b) {
    switch (b) {
        case SGSponsorBlockBehaviorSkip: return 0;
        case SGSponsorBlockBehaviorPrompt: return 1;
        case SGSponsorBlockBehaviorShowOnly: return 2;
        case SGSponsorBlockBehaviorOff: return 3;
    }
    return 3;
}

static SGSponsorBlockBehavior behaviorForSegmentIndex(NSInteger idx) {
    switch (idx) {
        case 0: return SGSponsorBlockBehaviorSkip;
        case 1: return SGSponsorBlockBehaviorPrompt;
        case 2: return SGSponsorBlockBehaviorShowOnly;
        case 3: return SGSponsorBlockBehaviorOff;
    }
    return SGSponsorBlockBehaviorOff;
}

NSString *SGSponsorBlockSummary(void) {
    NSUInteger active = 0;
    for (size_t i = 0; i < kCategoryCount; i++) {
        if (SGSponsorBlockCategoryBehavior(kCategories[i].key) != SGSponsorBlockBehaviorOff) active++;
    }
    return active ? [NSString stringWithFormat:SGL(@"%lu active"), (unsigned long)active] : @"None";
}

BOOL SGSponsorBlockSubSwitchEnabled(NSString *key) {
    return SGEnabled(key);
}

static SGModRow *categorySegmentRow(const SGCategorySpec *spec) {
    NSString *catKey = spec->key;
    NSString *catTitle = spec->rowTitle;
    NSArray<NSString *> *segments = @[@"Auto", @"Prompt", @"Show", @"Off"];

    SGModRow *row = SGSegmentRow(catTitle, nil, segments, ^NSInteger {
        return segmentIndexForBehavior(SGSponsorBlockCategoryBehavior(catKey));
    }, ^(NSInteger index) {
        SGSetSponsorBlockCategoryBehavior(catKey, behaviorForSegmentIndex(index));
    });

    row.swatch = ^UIColor *{
        return SGSponsorBlockCategoryColor(catKey);
    };

    row.colorAction = ^{
        UIColor *cur = SGSponsorBlockCategoryColor(catKey);
        NSInteger currentRGB = colorToRGB(cur);
        SGPickColor(catTitle, currentRGB, ^(NSInteger rgb) {
            SGSetSponsorBlockCategoryColor(catKey, rgb);
        });
    };

    return row;
}

// "3 s", "0.5 s", in the region's decimals and the language's unit.
static NSString *secondsText(double value) {
    return [NSString stringWithFormat:SGL(@"%@ s"), [NSString localizedStringWithFormat:lround(value * 10) % 10 ? @"%.1f" : @"%.0f", value]];
}

static UIViewController *sponsorBlockAdvancedPage(void) {
    __block __weak SGModPage *weakPage = nil;

    SGModRow *serverRow = SGWithSymbol(SGWithStyle(SGActionRow(@"Server URL", @"Custom SponsorBlock API server address", ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Server URL")
                                                                       message:SGL(@"Enter custom SponsorBlock API server address (default: https://sponsor.ajay.app)")
                                                                preferredStyle:UIAlertControllerStyleAlert];
        __weak UIAlertController *weakAlert = alert;
        UIAlertAction *save = [UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            UITextField *tf = weakAlert.textFields.firstObject;
            SGSetSponsorBlockServerURL(tf.text);
            SGSponsorBlockReload();
            [weakPage.tableView reloadData];
        }];
        // An address that is not https with a host would be stored as the default without a word, so Save waits
        // for one that is; an empty field is the default and can be saved.
        __weak UIAlertAction *weakSave = save;
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.placeholder = @"https://sponsor.ajay.app";
            textField.text = SGSponsorBlockServerURL();
            textField.keyboardType = UIKeyboardTypeURL;
            textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            textField.autocorrectionType = UITextAutocorrectionTypeNo;
            [textField addAction:[UIAction actionWithHandler:^(UIAction *action) {
                weakSave.enabled = SGSponsorBlockServerURLIsValid(weakAlert.textFields.firstObject.text);
            }] forControlEvents:UIControlEventEditingChanged];
        }];
        [alert addAction:save];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset to Default") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGSetSponsorBlockServerURL(nil);
            SGSponsorBlockReload();
            [weakPage.tableView reloadData];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), SGActionStyleEdit), @"network");
    serverRow.value = ^NSString *{
        return SGSponsorBlockServerURL();
    };

    SGModRow *minDuration = SGFormerly(SGSliderRow(@"Shortest segment to skip", nil, 0.0, 30.0, 0.5,
        ^double { return SGSponsorBlockMinDuration(); },
        ^(double value) { SGSetSponsorBlockMinDuration(value); },
        ^NSString *(double value) { return secondsText(value); }), @"Min segment duration");

    SGModRow *toastDuration = SGFormerly(SGSliderRow(@"Message duration", nil, 1.0, 8.0, 0.2,
        ^double { return SGSponsorBlockToastDuration(); },
        ^(double value) { SGSetSponsorBlockToastDuration(value); },
        ^NSString *(double value) { return secondsText(value); }), @"Toast duration");
    toastDuration.neutral = @3;   // where it stands until moved

    SGModRow *promptDuration = SGSliderRow(@"Prompt duration", nil, 5.0, SGSponsorBlockPromptDurationInfinite, 5.0,
        ^double { return SGSponsorBlockPromptDuration(); },
        ^(double value) { SGSetSponsorBlockPromptDuration(value); },
        ^NSString *(double value) {
            return value >= SGSponsorBlockPromptDurationInfinite ? SGL(@"Until end") : secondsText(value);
        });

    SGModRow *resetAction = SGWithSymbol(SGFormerly(SGEraseRow(@"Reset SponsorBlock settings", @"Server, durations, switches, categories and colors", ^{
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(@"Reset what?")
                                                                        message:nil
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
        void (^resetSettings)(BOOL) = ^(BOOL includeStats) {
            SGSetEnabled(SGKeySponsorBlockOverlay, YES);
            SGSetEnabled(SGKeySponsorBlockShowToast, YES);
            SGSetEnabled(SGKeySponsorBlockHaptics, YES);
            SGSetEnabled(SGKeySponsorBlockRespectManual, YES);
            SGResetSponsorBlockCategoriesToDefaults();
            if (includeStats) SGResetSponsorBlockStats();
            SGSetSponsorBlockMinDuration(0.0);
            SGSetSponsorBlockToastDuration(3.0);
            SGSetSponsorBlockPromptDuration(SGSponsorBlockPromptDurationInfinite);
            SGSetSponsorBlockServerURL(nil);
            SGSponsorBlockReload();
            [weakPage.tableView reloadData];
        };
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Settings (toggles + categories + colors)") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            resetSettings(NO);
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Everything (settings + statistics)") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            resetSettings(YES);
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        UIView *source = weakPage.view ?: SGTopController().view;
        sheet.popoverPresentationController.sourceView = source;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds), 1, 1);
        sheet.popoverPresentationController.permittedArrowDirections = 0;
        SGPresentDark(sheet);
        [SGTopController() presentViewController:sheet animated:YES completion:nil];
    }), @"Reset advanced settings"), @"arrow.counterclockwise");

    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Advanced" intro:nil sections:@[
        SGSection(@"Server", @[serverRow]),
        SGSection(@"Tuning", @[minDuration, toastDuration, promptDuration]),
        SGSection(nil, @[resetAction]),
    ] footer:nil];
    weakPage = page;
    return page;
}

// Submitting and voting: the switch, and the private id that is made at the first use. The id is not shown.
static SGModSection *contributeSection(void (^reload)(void)) {
    SGModRow *contribute = SGWithSymbol(SGOptionRow(@"Submit and vote", nil, SGKeySponsorBlockContribute), @"square.and.pencil");
    contribute.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };

    SGModRow *identity = SGWithSymbol(SGStatRow(@"Private user ID", ^NSString *{
        NSString *server = SGSponsorBlockServerURL(), *other = SGSponsorBlockOtherUserIDServer(server);
        if (SGSponsorBlockUserID(server)) return SGL(@"Saved");
        return other ? [NSString stringWithFormat:SGL(@"Saved for %@"), other] : SGL(@"Made at first use");
    }), @"person.badge.key");

    SGModRow *paste = SGWithSymbol(SGWithStyle(SGActionRow(@"Use an existing ID", nil, ^{
        NSString *server = SGSponsorBlockServerURL();
        NSString *message = [NSString stringWithFormat:@"%@\n%@: %@", SGL(@"Paste your private SponsorBlock user ID. Keep it secret."),
                             SGL(@"Server"), SGSponsorBlockServerName(server)];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Use an existing ID")
                                                                        message:message
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        __weak UIAlertController *weakAlert = alert;
        UIAlertAction *save = [UIAlertAction actionWithTitle:SGL(@"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            SGSponsorBlockSetUserID(weakAlert.textFields.firstObject.text, server);
            reload();
        }];
        save.enabled = NO;
        __weak UIAlertAction *weakSave = save;
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.secureTextEntry = YES;
            textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
            textField.autocorrectionType = UITextAutocorrectionTypeNo;
            [textField addAction:[UIAction actionWithHandler:^(UIAction *action) {
                NSString *text = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                weakSave.enabled = SGSponsorBlockUserIDIsValid(text);
            }] forControlEvents:UIControlEventEditingChanged];
        }];
        [alert addAction:save];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), SGActionStyleEdit), @"key");

    SGModRow *reset = SGWithSymbol(SGEraseRow(@"Reset ID", nil, ^{
        NSString *server = SGSponsorBlockServerURL();
        NSString *message = [NSString stringWithFormat:@"%@\n\n%@: %@", SGL(@"A new ID is made at your next submission or vote. The old one cannot be recovered, so your past submissions stop being yours."),
                             SGL(@"Server"), SGSponsorBlockServerName(server)];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Reset ID?")
                                                                        message:message
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGSponsorBlockResetUserID(server);
            reload();
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), @"arrow.counterclockwise");

    return SGNotedSection(@"Contribute", @[contribute, identity, paste, reset],
                          @"Adds SponsorBlock to the player's ⋯ menu for episodes and a vote button to the skip banner. What you send is public.");
}

UIViewController *SGSponsorBlockSettingsPage(void) {
    __block __weak SGModPage *weakPage = nil;

    SGModRow *overlay = SGWithSymbol(SGSwitchRow(@"Show colored overlay on progress bar", nil, SGKeySponsorBlockOverlay), @"chart.bar.xaxis");
    overlay.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };

    SGModRow *toast = SGWithSymbol(SGFormerly(SGSwitchRow(@"Show a message when skipping", nil, SGKeySponsorBlockShowToast), @"Show toast when skipping"), @"bell");
    toast.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };

    SGModRow *haptics = SGWithSymbol(SGSwitchRow(@"Haptic feedback", nil, SGKeySponsorBlockHaptics), @"iphone.radiowaves.left.and.right");
    haptics.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };

    SGModRow *respectManual = SGWithSymbol(SGFormerly(SGSwitchRow(@"Don't skip a part I go back to", nil, SGKeySponsorBlockRespectManual), @"Respect manual seek (don't re-skip)"), @"slider.horizontal.below.rectangle");
    respectManual.changed = ^(BOOL on) { SGSponsorBlockPreferencesDidChange(); };

    NSMutableArray<SGModRow *> *categories = [NSMutableArray arrayWithCapacity:kCategoryCount + 1];
    for (size_t i = 0; i < kCategoryCount; i++) {
        [categories addObject:categorySegmentRow(&kCategories[i])];
    }

    SGModRow *resetCategoriesRow = SGWithSymbol(SGEraseRow(@"Reset categories and colors", @"Restore default behaviors and segment colors", ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Reset categories and colors?")
                                                                        message:SGL(@"This restores all categories to their default behaviors and segment colors.")
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGResetSponsorBlockCategoriesToDefaults();
            [weakPage.tableView reloadData];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), @"arrow.counterclockwise");
    [categories addObject:resetCategoriesRow];

    SGModRow *advancedNav = SGWithSymbol(SGIndexedPageRow(@"Advanced", ^UIViewController *{ return sponsorBlockAdvancedPage(); }), @"gearshape.2");

    SGModRow *statRow = SGWithSymbol(SGStatRow(@"Segments skipped", ^NSString *{
        return @(SGSponsorBlockSkipCount()).stringValue;
    }), @"number");

    SGModRow *timeRow = SGWithSymbol(SGStatRow(@"Time saved", ^NSString *{
        return SGLTimeSaved(SGSponsorBlockTimeSaved());
    }), @"clock");

    SGModRow *resetStatsRow = SGWithSymbol(SGEraseRow(@"Reset statistics", nil, ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Reset statistics?")
                                                                        message:SGL(@"This clears your skipped segment count and time saved.")
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGResetSponsorBlockStats();
            [weakPage.tableView reloadData];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        SGPresentDark(alert);
        [SGTopController() presentViewController:alert animated:YES completion:nil];
    }), @"trash");

    SGModRow *eeveeLink = SGWithSymbol(SGLinkRow(@"EeveeSpotify Reincarnated on GitHub", nil, @"https://github.com/SideloadLabs/EeveeSpotifyReincarnated"), @"link");
    SGModRow *extLink = SGWithSymbol(SGLinkRow(@"Spot-SponsorBlock-Extension on GitHub", nil, @"https://github.com/Spot-SponsorBlock/Spot-SponsorBlock-Extension"), @"link");
    SGModRow *sbLink = SGWithSymbol(SGLinkRow(@"SponsorBlock", nil, @"https://sponsor.ajay.app"), @"safari");

    NSString *headerSectionFooter = @"Skips community-marked segments in podcast episodes.";
    NSString *categoriesFooter = @"Auto skips the segment. Prompt asks first. Show only marks it on the progress bar. Off ignores it. Tap a circle to change its color.";
    NSString *creditsFooter = @"Segment data from the SponsorBlock community (sponsor.ajay.app). Ported from EeveeSpotify Reincarnated (GPL-3.0), based on Spot-SponsorBlock-Extension.";

    SGModPage *page = [[SGModPage alloc] initWithTitle:@"SponsorBlock settings" intro:nil sections:@[
        SGNotedSection(nil, @[overlay, toast, haptics, respectManual], headerSectionFooter),
        SGNotedSection(@"Categories", categories, categoriesFooter),
        contributeSection(^{ [weakPage.tableView reloadData]; }),
        SGSection(nil, @[advancedNav]),
        SGSection(@"Statistics", @[statRow, timeRow, resetStatsRow]),
        SGNotedSection(@"Credits", @[eeveeLink, extLink, sbLink], creditsFooter),
    ] footer:nil];
    weakPage = page;
    return page;
}
