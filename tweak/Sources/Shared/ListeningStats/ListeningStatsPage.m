// ListeningStats.h says what Listening stats is. This is its page: a row per period, which opens its own page
// (SGPeriodPage.m), the switch, the export picked and merged in, the log shared as an export of its own, and the log erased.
// Built from SGModPage's rows, so it looks the same under either look.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "ListeningStats.h"
#import "SGPlayLog.h"
#import "SGOtherPlays.h"
#import "StatsPages.h"

static NSString *const kPeriodNames[] = {@"Today", @"Past week", @"Past month", @"Past year", @"All time"};
static const NSInteger kPeriodDays[] = {1, 7, 30, 365, 0};
enum { kPeriods = 5 };

// The listening time of each period; nil before they are first in. The rows ask every second, so the plays are added
// up again only when they changed or the minute did, and the last sums stand meanwhile. `filled` runs once new ones are in.
static NSArray<NSNumber *> *sums(void (^filled)(void)) {
    static NSArray<NSNumber *> *last;
    static NSUInteger changes;
    static int64_t minute;
    static BOOL adding;
    SGPlayLog *log = SGListeningLog();
    int64_t now = (int64_t)time(NULL);
    if (adding || (last && changes == log.changes && minute == now / 60)) return last;
    adding = YES;
    changes = log.changes;
    minute = now / 60;
    [log withPlays:^(NSArray<SGPlay *> *plays) {
        NSMutableArray<NSNumber *> *added = [NSMutableArray arrayWithCapacity:kPeriods];
        NSCalendar *calendar = SGTimesCalendar();
        for (NSUInteger period = 0; period < kPeriods; period++) {
            int64_t since = SGSpanOfPastDays(kPeriodDays[period], now, calendar).from, ms = 0;
            for (SGPlay *play in plays) if (play.end >= since) ms += play.ms;
            [added addObject:@(ms)];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            adding = NO;
            last = added;
            filled();
        });
    }];
    return last;
}

#pragma mark - import

// From the pick until the plays are merged: the import row reads Importing… and takes no second pick.
static BOOL sg_importing;

@interface SGExportPicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, weak) UITableViewController *page;
@end

@implementation SGExportPicker

// The export runs to tens of megabytes, so it is unzipped and parsed off the main thread, and the log merges it on
// a queue of its own.
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    UITableViewController *page = self.page;
    sg_importing = YES;
    [page.tableView reloadData];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, SGL(@"Importing"));
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSArray<SGPlay *> *> *read = [NSMutableArray array];
        NSUInteger plays = 0;
        for (NSURL *url in urls) {
            NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
            NSArray<NSData *> *jsons = [url.pathExtension.lowercaseString isEqualToString:@"zip"] ? SGJSONFilesInZip(data) : (data ? @[data] : @[]);
            for (NSData *json in jsons) {
                NSArray<SGPlay *> *found = SGPlaysFromExport(json);
                if (!found) continue;
                [read addObject:found];
                plays += found.count;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUInteger files = read.count;
            if (!files) {
                sg_importing = NO;
                [page.tableView reloadData];
                SGShowToast(SGL(@"No listening history found"), SGL(@"Pick the StreamingHistory_music or Streaming_History_Audio files of Spotify's data export, or the zip they came in."));
                return;
            }
            [SGListeningLog() merge:read then:^(NSUInteger added) {
                sg_importing = NO;
                SGLog(@"stats: %lu plays in %lu files, %lu new", (unsigned long)plays, (unsigned long)files, (unsigned long)added);
                [page.tableView reloadData];
                SGShowToast(SGL(@"Imported"), files == 1
                              ? [NSString stringWithFormat:SGL(@"%@ added from 1 file, %lu skipped as already here."), SGStatsPlays(added), (unsigned long)(plays - added)]
                              : [NSString stringWithFormat:SGL(@"%@ added from %lu files, %lu skipped as already here."), SGStatsPlays(added), (unsigned long)files, (unsigned long)(plays - added)]);
            }];
        });
    });
}

@end

static void pickExport(UITableViewController *page) {
    if (sg_importing) return;
    static SGExportPicker *delegate;
    if (!delegate) delegate = [SGExportPicker new];
    delegate.page = page;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeJSON, UTTypeZIP] asCopy:YES];
    picker.allowsMultipleSelection = YES;
    picker.delegate = delegate;
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

#pragma mark - export

// From the tap until the share sheet: the export row reads Exporting… and takes no second tap.
static BOOL sg_exporting;

// The plays are not in the settings backup, so they leave as a file of Spotify's extended streaming history,
// which the import above reads back. The file is built off the main thread, as the log can hold 100k plays;
// the share sheet waits on it, so at the import's QoS.
static void exportHistory(UITableViewController *page) {
    if (sg_exporting) return;
    sg_exporting = YES;
    [page.tableView reloadData];
    [SGListeningLog() read:^(NSArray<SGPlay *> *plays) {
        if (!plays.count) {
            sg_exporting = NO;
            [page.tableView reloadData];
            SGShowToast(SGL(@"Nothing to export"), SGL(@"No plays are recorded or imported yet."));
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSData *data = SGExtendedHistoryJSON(plays);
            NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"Streaming_History_Audio_Vitrine.json"]];
            BOOL written = data && [data writeToURL:url atomically:YES];
            dispatch_async(dispatch_get_main_queue(), ^{
                sg_exporting = NO;
                [page.tableView reloadData];
                SGLog(@"stats: %lu plays %@", (unsigned long)plays.count, written ? @"exported" : @"not exported, the file was not written");
                if (!written) {
                    SGShowNotice(nil, SGL(@"Not Exported"), SGL(@"The file could not be written. Free some space on this device and try again."));
                    return;
                }
                // The file can run to tens of MB, so it goes once the sheet is done with it: when an activity completed,
                // or the sheet was closed without one. An activity cancelled with no completion leaves the sheet up.
                SGShareFile(url, ^(UIActivityType activity, BOOL completed, NSArray *items, NSError *error) {
                    if (completed || !activity) [NSFileManager.defaultManager removeItemAtURL:url error:nil];
                });
            });
        });
    }];
}

static void confirmErase(UITableViewController *page) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Erase Listening History?")
                                                                  message:SGL(@"Every play here is deleted, whether recorded on this phone, imported or from other devices. Spotify's own history is untouched.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Erase") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [SGListeningLog() erase];
        [SGListeningChosenLog() erase];
        SGListeningForgetPlay();
        [page.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

#pragma mark - page

// The settings search makes the page too, to read its rows, so the list is asked for once the page is on the screen.
@interface SGListeningPage : SGModPage
@end

@implementation SGListeningPage

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self askOthers];
}

- (void)askOthers {
    __weak SGListeningPage *weakSelf = self;
    SGListeningAskOthers(^{ [weakSelf readValues]; });
}

@end

UIViewController *SGListeningStatsPage(void) {
    __block __weak SGListeningPage *weakPage;
    NSMutableArray<SGModRow *> *periods = [NSMutableArray array];
    for (NSUInteger i = 0; i < kPeriods; i++) {
        NSString *name = kPeriodNames[i];
        SGModRow *row = SGPageRow(name, ^UIViewController *{ return SGListeningPeriodPage(name, kPeriodDays[i]); });
        row.value = ^NSString *{
            NSArray<NSNumber *> *all = sums(^{ [weakPage readValues]; });
            return all ? SGStatsDuration(all[i].longLongValue) : SGStatsLoading;
        };
        [periods addObject:row];
    }
    [periods addObject:SGPageRow(@"Choose dates", ^UIViewController *{ return SGListeningPeriodPage(@"Choose dates", SGStatsPickedDates); })];

    SGModRow *record = SGSwitchRow(@"Record plays", nil, SGKeyListeningStats);
    // Spotify's list also has what is played while this is off.
    record.changed = ^(BOOL on) {
        int64_t now = (int64_t)time(NULL);
        [SGListeningLog() withOthers:^BOOL(SGOtherPlays *kept) { [kept recording:on at:now]; return YES; } then:nil];
        // The song that plays is this phone's from now on.
        if (on) SGListeningForgetPlay();
    };
    SGModRow *others = SGOptionRow(@"Plays from other devices", @"From Spotify's list of your recent plays. Listening times are estimates.", SGKeyOtherPlays);
    others.waitsOn = SGKeyListeningStats;
    others.info = @"Vitrine asks Spotify for this list when you open this page, at most once an hour. The list has no listening times. A song counts with its full length when the next one began as it ended, and otherwise as a play with no time. Songs you repeated can be missing. Plays on this phone from before Vitrine recorded them count too. These plays are not in the export.";
    SGModRow *import = SGWithSymbol(SGStatActionRow(@"Import Spotify's data export", nil,
                                                    ^NSString *{ return sg_importing ? @"Importing…" : nil; }, nil), @"square.and.arrow.down");
    import.info = @"In Spotify's account privacy settings, ask for your data: the account data's StreamingHistory_music files, or the extended streaming history's Streaming_History_Audio files. Pick the JSON files or the zip they came in. Plays already here are skipped.";
    SGModRow *exportRow = SGWithSymbol(SGStatActionRow(@"Export listening history",
                                                       @"Every play recorded or imported here, as a Streaming_History_Audio file that this page imports again",
                                                       ^NSString *{ return sg_exporting ? @"Exporting…" : nil; }, nil), @"square.and.arrow.up");
    SGModRow *erase = SGWithSymbol(SGEraseRow(@"Erase listening history", nil, nil), @"trash");
    SGListeningPage *page = [[SGListeningPage alloc] initWithTitle:@"Listening stats" intro:nil sections:@[
        SGSection(nil, periods),
        SGSection(nil, @[SGPageRow(@"Recently played", ^UIViewController *{ return SGListeningRecentPage(); })]),
        SGNotedSection(@"Listening history", @[
            record,
            others,
            SGOptionRow(@"Your plays in menus", @"In the ⋯ menu of songs, albums and artists", SGKeyStatsMenu),
            import, exportRow,
        ], @"A play counts once it has run 30 seconds, or half of a shorter track. Everything stays on this phone."),
        SGSection(nil, @[erase]),
    ] footer:nil];
    weakPage = page;
    others.changed = ^(BOOL on) {
        // The plays that count are others now.
        [SGListeningLog() withOthers:^BOOL(SGOtherPlays *kept) { return YES; } then:^(BOOL changed) { [weakPage readValues]; }];
        [weakPage askOthers];
    };
    import.action = ^{ pickExport(weakPage); };
    exportRow.action = ^{ exportHistory(weakPage); };
    erase.action = ^{ confirmErase(weakPage); };
    return page;
}
