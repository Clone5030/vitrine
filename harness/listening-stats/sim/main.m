// Mod Settings > Listening stats (Shared/ListeningStats) in the simulator: the page on the real Settings/ framework,
// the recorder of ListeningStats.x fed player states by hand, and an export picked through the page's own picker
// delegate. The launch line plays actions, one every 0.7 s from 1 s in; screenshot after.
//
//     THEOS=$HOME/theos ./build-sim.sh && xcrun simctl install <udid> build/sim/ListeningStatsHarness.app
//     xcrun simctl launch <udid> com.vitrine.listeningstatsharness [action...]
//
// Actions: erase (the log emptied), seed (a week, a month and a year of plays merged in), history (three years of plays whose
// tops change, for the chart), young (three days of plays, too few for it), record (a track played
// 31 s, one played 5 s, one paused after 10 s for 10 s and played 25 s more, then playback stopped: takes 82 s, so put it
// last), stuck (a song that only buffers, and one that buffers before and after 7 s of sound: takes 23 s), pick (an extended export and a zip of a basic one handed to the picker's delegate as if picked),
// select=<section>.<row> (a tap on a row of the page on top), segment=<n>.<index> (a tap on the page's nth segment control),
// date=<n>.<days> (the nth date picker set to so many days ago), show=<section> (that section scrolled to the top), pop, bottom, dump (the rows each section shows).
// recent (some days of plays with addresses, for Recently played), long (20,000 of them over three years), off and on (Record plays),
// open (Recently played pushed, and how long until its rows are drawn), far (to the middle of the list), appear (the page on top comes on screen again),
// zone (the phone is in Tokyo now), voice (what VoiceOver says of the rows in sight), tell (a play recorded while it is open).
// big (200,000 plays over ten years, of 9,000 songs) goes before the page is built, as erase, seed, history and young do.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/ListeningStats/SGPlayLog.h"

extern id<SGPlayerStateObserver> SGHarnessObserver;

static void findViews(UIView *root, Class kind, NSMutableArray *found) {
    if ([root isKindOfClass:kind]) [found addObject:root];
    for (UIView *sub in root.subviews) findViews(sub, kind, found);
}

static SGPlay *play(int64_t end, int64_t ms, NSString *title, NSString *artist, NSString *album) {
    SGPlay *p = [SGPlay new];
    p.end = end; p.ms = ms; p.title = title; p.artist = artist; p.album = album; p.uri = @"";
    return p;
}

static SPTPlayerState *state(NSString *uri, NSString *title, NSString *artist, double duration, BOOL playing) {
    SPTPlayerTrack *track = [SPTPlayerTrack new];
    [track setValue:uri forKey:@"URI"];
    [track setValue:title forKey:@"trackTitle"];
    [track setValue:artist forKey:@"artistName"];
    [track setValue:@{@"artist_name": artist ?: @"", @"album_title": @"Harness Album"} forKey:@"metadata"];
    SPTPlayerState *s = [SPTPlayerState new];
    [s setValue:track forKey:@"track"];
    [s setValue:@(playing) forKey:@"isPlaying"];
    [s setValue:@(!playing) forKey:@"isPaused"];
    [s setValue:@(duration) forKey:@"duration"];
    return s;
}

// The simulator's picker is a remote service that may never appear, so the page's picker is kept rather than
// presented, and pick hands its delegate the files.
static UIDocumentPickerViewController *SGHarnessPicker;

@implementation UIViewController (Harness)
- (void)harness_present:(UIViewController *)page animated:(BOOL)animated completion:(void (^)(void))completion {
    if ([page isKindOfClass:UIDocumentPickerViewController.class]) SGHarnessPicker = (UIDocumentPickerViewController *)page;
    else [self harness_present:page animated:animated completion:completion];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UINavigationController *nav;
@end

static NSArray<NSString *> *goesFirst(void) { return @[@"erase", @"seed", @"history", @"young", @"big", @"recent", @"long", @"off", @"on"]; }

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    method_exchangeImplementations(class_getInstanceMethod(UIViewController.class, @selector(presentViewController:animated:completion:)),
                                   class_getInstanceMethod(UIViewController.class, @selector(harness_present:animated:completion:)));
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    NSArray<NSString *> *actions = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
    // erase and seed go before the page is built, so it opens on them.
    for (NSString *action in actions) if ([goesFirst() containsObject:action]) [self run:action];
    self.nav = [[UINavigationController alloc] initWithRootViewController:SGListeningStatsPage()];
    self.window.rootViewController = self.nav;
    [self.window makeKeyAndVisible];
    __block NSUInteger i = 0;
    for (NSString *action in actions) {
        if ([goesFirst() containsObject:action]) continue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1 + 0.7 * i++) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSLog(@"[harness] %@", action);
            [self run:action];
        });
    }
    return YES;
}

- (UITableView *)table {
    return ((UITableViewController *)self.nav.topViewController).tableView;
}

- (void)after:(double)seconds do:(void (^)(void))block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

- (void)record {
    id<SGPlayerStateObserver> o = SGHarnessObserver;
    __block NSUInteger before = 0;
    [SGListeningLog() read:^(NSArray<SGPlay *> *plays) { before = plays.count; }];
    [o playerStateDidChange:state(@"spotify:track:long", @"Played Long", @"Recorder", 200, YES)];
    [self after:31 do:^{ [o playerStateDidChange:state(@"spotify:track:skip", @"Skipped", @"Recorder", 200, YES)]; }];
    [self after:36 do:^{ [o playerStateDidChange:state(@"spotify:track:paused", @"Paused Between", @"Recorder", 200, YES)]; }];
    [self after:46 do:^{ [o playerStateDidChange:state(@"spotify:track:paused", @"Paused Between", @"Recorder", 200, NO)]; }];
    [self after:56 do:^{ [o playerStateDidChange:state(@"spotify:track:paused", @"Paused Between", @"Recorder", 200, YES)]; }];
    [self after:81 do:^{ [o playerStateDidChange:state(nil, nil, nil, 0, NO)]; }];
    [self after:82 do:^{ [SGListeningLog() read:^(NSArray<SGPlay *> *plays) {
        NSLog(@"[harness] record: %lu new plays (expected 2: Played Long about 31 s, Paused Between about 35 s; timers run late by up to a few percent)", (unsigned long)(plays.count - before));
        for (SGPlay *p in [plays subarrayWithRange:NSMakeRange(before, plays.count - before)]) {
            NSLog(@"[harness] recorded %@ / %@ / %@ / %@, %lld ms", p.uri, p.title, p.artist, p.album, p.ms);
        }
        [self.table reloadData];
    }]; }];
}

// A song that buffers, as PlayerState.x tells it: every report, and then the change of song.
- (void)report:(NSString *)title buffering:(BOOL)buffering changed:(BOOL)changed {
    SPTPlayerState *s = state([@"spotify:track:" stringByAppendingString:title], title, @"Recorder", 10, YES);
    [s setValue:@(buffering) forKey:@"isBuffering"];
    [SGHarnessObserver playerStateDidReport:s];
    if (changed) [SGHarnessObserver playerStateDidChange:s];
}

- (void)stuck {
    __block NSUInteger before = 0;
    [SGListeningLog() read:^(NSArray<SGPlay *> *plays) { before = plays.count; }];
    [self report:@"Never Heard" buffering:YES changed:YES];
    [self after:8 do:^{ [self report:@"Heard Late" buffering:YES changed:YES]; }];
    [self after:10 do:^{ [self report:@"Heard Late" buffering:NO changed:NO]; }];
    [self after:17 do:^{ [self report:@"Heard Late" buffering:YES changed:NO]; }];
    [self after:22 do:^{ [SGHarnessObserver playerStateDidChange:state(nil, nil, nil, 0, NO)]; }];
    [self after:23 do:^{ [SGListeningLog() read:^(NSArray<SGPlay *> *plays) {
        NSLog(@"[harness] stuck: %lu new plays (expected 1: Heard Late about 7 s)", (unsigned long)(plays.count - before));
        for (SGPlay *p in [plays subarrayWithRange:NSMakeRange(before, plays.count - before)]) NSLog(@"[harness] recorded %@, %lld ms", p.title, p.ms);
    }]; }];
}

// An extended export and a zip holding a basic one with one play the extended has and one it has not.
- (void)pick {
    NSString *dir = NSTemporaryDirectory();
    int64_t now = time(NULL);
    NSDateFormatter *f = [NSDateFormatter new];
    f.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    NSString *ts = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:now - 3600]];
    NSArray *extended = @[@{@"ts": ts, @"ms_played": @180000, @"master_metadata_track_name": @"Imported Song",
                            @"master_metadata_album_artist_name": @"Exporter", @"master_metadata_album_album_name": @"Export Album",
                            @"spotify_track_uri": @"spotify:track:imported"}];
    NSURL *json = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"Streaming_History_Audio_2026.json"]];
    [[NSJSONSerialization dataWithJSONObject:extended options:0 error:nil] writeToURL:json atomically:YES];
    // A stored zip of one file, written by hand: the simulator has no zip tool to run.
    f.dateFormat = @"yyyy-MM-dd HH:mm";
    NSArray *basic = @[@{@"endTime": [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:now - 3600]], @"artistName": @"Exporter",
                         @"trackName": @"Imported Song", @"msPlayed": @180000},
                       @{@"endTime": [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:now - 7200]], @"artistName": @"Exporter",
                         @"trackName": @"Only In Basic", @"msPlayed": @90000}];
    NSData *body = [NSJSONSerialization dataWithJSONObject:basic options:0 error:nil];
    NSData *name = [@"Spotify Account Data/StreamingHistory_music_0.json" dataUsingEncoding:NSUTF8StringEncoding];
    uint32_t crc = 0;   // not checked by the reader
    NSMutableData *zip = [NSMutableData data];
    void (^u16)(uint32_t) = ^(uint32_t v) { uint16_t x = (uint16_t)v; [zip appendBytes:&x length:2]; };
    void (^u32)(uint32_t) = ^(uint32_t v) { [zip appendBytes:&v length:4]; };
    u32(0x04034b50); u16(10); u16(0); u16(0); u16(0); u16(0); u32(crc); u32((uint32_t)body.length); u32((uint32_t)body.length);
    u16((uint32_t)name.length); u16(0); [zip appendData:name]; [zip appendData:body];
    uint32_t central = (uint32_t)zip.length;
    u32(0x02014b50); u16(20); u16(10); u16(0); u16(0); u16(0); u16(0); u32(crc); u32((uint32_t)body.length); u32((uint32_t)body.length);
    u16((uint32_t)name.length); u16(0); u16(0); u16(0); u16(0); u32(0); u32(0); [zip appendData:name];
    uint32_t centralSize = (uint32_t)zip.length - central;
    u32(0x06054b50); u16(0); u16(0); u16(1); u16(1); u32(centralSize); u32(central); u16(0);
    NSURL *zipURL = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"my_spotify_data.zip"]];
    [zip writeToURL:zipURL atomically:YES];

    // The import row presents the picker; it is handed the files the way the system would.
    UIDocumentPickerViewController *picker = SGHarnessPicker;
    NSLog(@"[harness] presented %@, multiple %d", NSStringFromClass(picker.class), picker.allowsMultipleSelection);
    [picker.delegate documentPicker:picker didPickDocumentsAtURLs:@[json, zipURL]];
    // The import row while the files are read, before the merge comes back, and the guard against a second pick.
    UITableView *table = self.table;
    UITableViewCell *row = [table.dataSource tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:2]];
    SGHarnessPicker = nil;
    [table.delegate tableView:table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:2]];
    NSLog(@"[harness] importing: the row reads \"%@\", a second tap %@", [(UILabel *)row.accessoryView text],
          SGHarnessPicker ? @"opens the picker again" : @"is ignored");
    [self after:1.5 do:^{
        UITableViewCell *after = [table.dataSource tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:2]];
        NSLog(@"[harness] imported: the row reads \"%@\"", [(UILabel *)after.accessoryView text]);
    }];
    [self after:2 do:^{
        UIView *toast;
        for (UIView *view in self.nav.view.window.subviews) if ([view isKindOfClass:NSClassFromString(@"SGToast")]) toast = view;
        NSLog(@"[harness] import says \"%@\"", toast.accessibilityLabel);
    }];
}

- (void)waitForRows:(CFAbsoluteTime)start pushed:(double)pushed {
    dispatch_async(dispatch_get_main_queue(), ^{
        UITableView *table = self.table;
        BOOL there = [table.dataSource tableView:table numberOfRowsInSection:0] > 1 && table.visibleCells.count > 1;
        if (!there && CFAbsoluteTimeGetCurrent() - start < 5) return [self waitForRows:start pushed:pushed];
        NSLog(@"[harness] opened: %ld days, %lu cells made, the tap held main %.1f ms, the rows were there after %.0f ms", (long)table.numberOfSections, (unsigned long)table.visibleCells.count, pushed * 1000, (CFAbsoluteTimeGetCurrent() - start) * 1000);
    });
}

- (void)run:(NSString *)action {
    NSArray<NSString *> *parts = [action componentsSeparatedByString:@"="];
    NSString *verb = parts.firstObject, *value = parts.count > 1 ? parts[1] : @"";
    UITableView *table = self.table;
    if ([verb isEqualToString:@"erase"]) {
        [SGListeningLog() erase];
    } else if ([verb isEqualToString:@"seed"]) {
        int64_t now = time(NULL), day = 86400;
        NSMutableArray *plays = [NSMutableArray array];
        for (int i = 0; i < 12; i++) [plays addObject:play(now - day - i * 400, 210000, @"Midnight City", @"M83", @"Hurry Up, We're Dreaming")];
        for (int i = 0; i < 7; i++) [plays addObject:play(now - 2 * day - i * 400, 250000, @"Windowlicker", @"Aphex Twin", @"Windowlicker")];
        for (int i = 0; i < 5; i++) [plays addObject:play(now - 3 * day - i * 400, 300000, @"Teardrop", @"Massive Attack", @"Mezzanine")];
        for (int i = 0; i < 9; i++) [plays addObject:play(now - 20 * day - i * 400, 240000, @"Angel", @"Massive Attack", @"Mezzanine")];
        for (int i = 0; i < 30; i++) [plays addObject:play(now - 200 * day - i * 400, 200000, @"Xtal", @"Aphex Twin", @"Selected Ambient Works 85-92")];
        [plays addObject:play(now - 500 * day, 3600000, @"A Very Long Title That Will Not Fit On One Line Of The Row", @"Someone With A Long Name", @"")];
        [SGListeningLog() merge:@[plays] then:^(NSUInteger added) { NSLog(@"[harness] seeded %lu", (unsigned long)added); }];
    } else if ([verb isEqualToString:@"history"] || [verb isEqualToString:@"young"]) {
        // Each song is played most around a time of its own, so the places change over every period.
        NSArray<NSArray<NSString *> *> *songs = @[@[@"Midnight City", @"M83", @"Hurry Up, We're Dreaming"], @[@"Windowlicker", @"Aphex Twin", @"Windowlicker"],
            @[@"Teardrop", @"Massive Attack", @"Mezzanine"], @[@"Angel", @"Massive Attack", @"Mezzanine"], @[@"Xtal", @"Aphex Twin", @"Selected Ambient Works 85-92"],
            @[@"A Very Long Title That Will Not Fit On One Line Of The Row", @"Someone With A Long Name", @"An Album"], @[@"Roygbiv", @"Boards of Canada", @"Music Has the Right to Children"],
            @[@"Avril 14th", @"Aphex Twin", @"Drukqs"], @[@"Glory Box", @"Portishead", @"Dummy"], @[@"Roads", @"Portishead", @"Dummy"], @[@"Open Eye Signal", @"Jon Hopkins", @"Immunity"],
            @[@"Idioteque", @"Radiohead", @"Kid A"], @[@"Archangel", @"Burial", @"Untrue"], @[@"Halcyon", @"Orbital", @"Orbital 2"]];
        int64_t now = time(NULL), days = [verb isEqualToString:@"young"] ? 3 : 1100;
        NSMutableArray *plays = [NSMutableArray array];
        srand(3);
        for (int64_t day = 0; day < days; day++) for (int i = 0; i < 24; i++) {
            NSUInteger song = (NSUInteger)rand() % songs.count;
            double swing = sin(day / (4.0 + song * song) + song * 2) + 0.4 * sin(day / 90.0 + song);
            if (rand() / (double)RAND_MAX * 2.4 - 1.2 > swing) continue;
            [plays addObject:play(now - day * 86400 - i * 3000, 180000 + rand() % 90000, songs[song][0], songs[song][1], songs[song][2])];
        }
        [SGListeningLog() merge:@[plays] then:^(NSUInteger added) { NSLog(@"[harness] seeded %lu", (unsigned long)added); }];
    } else if ([verb isEqualToString:@"big"]) {
        int64_t now = time(NULL);
        NSMutableArray *plays = [NSMutableArray arrayWithCapacity:200000];
        srand(7);
        for (int64_t i = 0; i < 200000; i++) {
            int song = (rand() % 95) * (rand() % 95);   // the low numbers come up most
            [plays addObject:play(now - i * 1577 - rand() % 900, 60000 + rand() % 240000, [NSString stringWithFormat:@"Song %d", song],
                                  [NSString stringWithFormat:@"Artist %d", song % 1200], [NSString stringWithFormat:@"Album %d", song % 3100])];
        }
        [SGListeningLog() merge:@[plays] then:^(NSUInteger added) { NSLog(@"[harness] seeded %lu", (unsigned long)added); }];
    } else if ([verb isEqualToString:@"recent"] || [verb isEqualToString:@"long"]) {
        NSArray<NSArray<NSString *> *> *songs = @[@[@"Paper Lanterns", @"The Harbor Lights"], @[@"Slow Tide", @"Mira Vale"], @[@"Eleven Windows", @"North Pier"],
            @[@"Copper Rain", @"Ana Lindqvist"], @[@"A Very Long Title That Will Not Fit On One Line Of The Row", @"Someone With A Long Name, Another Name and a Third One"],
            @[@"Second Summer", @"Glass Orchard"], @[@"Night Bus", @"Tomas Reyes"], @[@"Halfway Home", @"The Harbor Lights"], @[@"Static Garden", @"Low Meadow"]];
        BOOL many = [verb isEqualToString:@"long"];
        int64_t now = time(NULL), count = many ? 20000 : 60;
        NSMutableArray *plays = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        for (int64_t i = 0; i < count; i++) {
            NSUInteger song = (NSUInteger)(i * 7 + i / 9) % songs.count;
            SGPlay *p = play(now - 600 - i * (many ? 4700 : 9000), 200000, songs[song][0], songs[song][1], @"");
            if (many) p.title = [NSString stringWithFormat:@"%@ %lld", p.title, i % 3000];
            // Night Bus has no address, as in the basic export, and Static Garden no cover.
            if (song != 6) p.uri = [NSString stringWithFormat:@"spotify:track:%@%lu", many ? @(i % 3000) : @"", (unsigned long)song];
            if (song == 8) p.uri = @"spotify:track:bare";
            [plays addObject:p];
        }
        [SGListeningLog() merge:@[plays] then:^(NSUInteger added) { NSLog(@"[harness] seeded %lu", (unsigned long)added); }];
        [SGListeningLog() forget];   // the page reads the file, as after a launch
    } else if ([verb isEqualToString:@"off"] || [verb isEqualToString:@"on"]) {
        SGSetEnabled(SGKeyListeningStats, [verb isEqualToString:@"on"]);
    } else if ([verb isEqualToString:@"open"]) {
        [SGListeningLog() forget];
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        [table.delegate tableView:table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        double pushed = CFAbsoluteTimeGetCurrent() - start;
        [self waitForRows:start pushed:pushed];
    } else if ([verb isEqualToString:@"far"]) {
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        [table setContentOffset:CGPointMake(0, table.contentSize.height / 2) animated:NO];
        [table layoutIfNeeded];
        NSLog(@"[harness] jumped to %.0f of %.0f pt in %.1f ms, %lu cells", table.contentOffset.y, table.contentSize.height, (CFAbsoluteTimeGetCurrent() - start) * 1000, (unsigned long)table.visibleCells.count);
    } else if ([verb isEqualToString:@"appear"]) {
        UIViewController *top = self.nav.topViewController;
        [top beginAppearanceTransition:NO animated:NO];
        [top endAppearanceTransition];
        [top beginAppearanceTransition:YES animated:NO];
        [top endAppearanceTransition];
    } else if ([verb isEqualToString:@"zone"]) {
        setenv("TZ", "Asia/Tokyo", 1);
        tzset();
        [NSTimeZone resetSystemTimeZone];
    } else if ([verb isEqualToString:@"voice"]) {
        for (UITableViewCell *cell in table.visibleCells) NSLog(@"[harness] VoiceOver: %@%s", cell.accessibilityLabel, cell.accessibilityTraits & UIAccessibilityTraitButton ? ", button" : "");
    } else if ([verb isEqualToString:@"tell"]) {
        [SGListeningLog() record:play(time(NULL), 60000, @"Just Heard", @"North Pier", @"")];
    } else if ([verb isEqualToString:@"record"]) {
        [self record];
    } else if ([verb isEqualToString:@"stuck"]) {
        [self stuck];
    } else if ([verb isEqualToString:@"pick"]) {
        [self pick];
    } else if ([verb isEqualToString:@"select"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@"."];
        [table.delegate tableView:table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:at[1].integerValue inSection:at[0].integerValue]];
    } else if ([verb isEqualToString:@"segment"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@"."];
        NSMutableArray<UISegmentedControl *> *controls = [NSMutableArray array];
        findViews(table, UISegmentedControl.class, controls);
        [controls sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return [@([a convertPoint:CGPointZero toView:table].y) compare:@([b convertPoint:CGPointZero toView:table].y)]; }];
        if ((NSUInteger)at[0].integerValue >= controls.count) return NSLog(@"[harness] no segment control %@ in sight", at[0]);
        UISegmentedControl *control = controls[(NSUInteger)at[0].integerValue];
        control.selectedSegmentIndex = at[1].integerValue;
        [control sendActionsForControlEvents:UIControlEventValueChanged];
    } else if ([verb isEqualToString:@"date"]) {
        NSArray<NSString *> *at = [value componentsSeparatedByString:@"."];
        NSMutableArray<UIDatePicker *> *pickers = [NSMutableArray array];
        findViews(table, UIDatePicker.class, pickers);
        UIDatePicker *picker = pickers[(NSUInteger)at[0].integerValue];
        picker.date = [NSDate dateWithTimeIntervalSinceNow:-86400.0 * at[1].integerValue];
        [picker sendActionsForControlEvents:UIControlEventValueChanged];
    } else if ([verb isEqualToString:@"show"]) {
        [table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:value.integerValue] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    } else if ([verb isEqualToString:@"pop"]) {
        [self.nav popViewControllerAnimated:YES];
    } else if ([verb isEqualToString:@"bottom"]) {
        CGFloat max = MAX(-table.adjustedContentInset.top, table.contentSize.height - table.bounds.size.height + table.adjustedContentInset.bottom);
        [table setContentOffset:CGPointMake(0, max) animated:NO];
    } else if ([verb isEqualToString:@"dump"]) {
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            NSMutableArray<NSString *> *rows = [NSMutableArray array];
            for (NSInteger row = 0; row < [table numberOfRowsInSection:section]; row++) {
                UITableViewCell *cell = [table.dataSource tableView:table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
                NSMutableArray<UILabel *> *labels = [NSMutableArray array];
                findViews(cell, UILabel.class, labels);
                NSMutableArray<NSString *> *texts = [NSMutableArray array];
                for (UILabel *label in labels) if (label.text.length) [texts addObject:label.text];
                [rows addObject:[texts componentsJoinedByString:@" | "]];
            }
            NSLog(@"[harness] section %ld: %@", (long)section, [rows componentsJoinedByString:@", "]);
        }
    }
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
