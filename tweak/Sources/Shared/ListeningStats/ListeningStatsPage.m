// ListeningStats.h says what Listening stats is. This is its page: the switch, a row per period opening
// its tops, the export picked and merged in, the log shared as an export of its own, and the log erased.
// Built from SGModPage's rows, so it looks the same under either look.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "ListeningStats.h"
#import "SGPlayLog.h"

static const int64_t kDay = 86400;

static NSString *duration(int64_t ms) {
    int64_t minutes = ms / 60000;
    if (minutes < 60) return [NSString stringWithFormat:@"%lld min", minutes];
    return [NSString stringWithFormat:@"%lld h %lld min", minutes / 60, minutes % 60];
}

static NSString *playsText(NSUInteger plays) {
    return [NSString stringWithFormat:SGL(plays == 1 ? @"%lu play" : @"%lu plays"), (unsigned long)plays];
}

static SGModSection *topSection(NSString *title, NSArray<SGStatEntry *> *entries) {
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    [entries enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
        NSString *plays = playsText(entry.plays);
        SGModRow *row = SGStatRow([NSString stringWithFormat:@"%lu. %@", (unsigned long)i + 1, entry.name], ^NSString *{ return plays; });
        row.subtitle = entry.detail;
        [rows addObject:row];
    }];
    if (!rows.count) [rows addObject:SGStatRow(@"Nothing yet", nil)];
    return SGSection(title, rows);
}

static NSString *const kLoading = @"Loading…";

// The tops come in under the two rows the page opens with, so none of its rows moves.
static NSArray<SGModSection *> *periodSections(SGStats *stats) {
    NSString *time = stats ? duration(stats.ms) : kLoading, *plays = stats ? playsText(stats.plays) : kLoading;
    SGModSection *totals = SGSection(nil, @[
        SGStatRow(@"Listening time", ^NSString *{ return time; }),
        SGStatRow(@"Plays", ^NSString *{ return plays; }),
    ]);
    if (!stats) return @[totals];
    return @[
        totals,
        topSection(@"Top tracks", stats.tracks),
        topSection(@"Top artists", stats.artists),
        topSection(@"Top albums", stats.albums),
    ];
}

// Added up once, as the page opens: the rows hand back what was worked out then.
static UIViewController *periodPage(NSString *title, int64_t since) {
    SGModPage *page = [[SGModPage alloc] initWithTitle:title intro:nil sections:periodSections(nil) footer:nil];
    __weak SGModPage *weakPage = page;
    [SGListeningLog() withPlays:^(NSArray<SGPlay *> *plays) {
        SGStats *stats = SGStatsSince(plays, since, 25);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakPage replaceSettingsSections:periodSections(stats)]; });
    }];
    return page;
}

static NSString *const kPeriodNames[] = {@"Past week", @"Past month", @"Past year", @"All time"};
static const int64_t kPeriodDays[] = {7, 30, 365, 0};
enum { kPeriods = 4 };

static int64_t periodStart(NSUInteger period, int64_t now) {
    return kPeriodDays[period] ? now - kPeriodDays[period] * kDay : 0;
}

// The listening time of each period and then the number of plays; nil before they are first in. The rows ask every
// second, so the plays are added up again only when they changed or the minute did, and the last sums stand
// meanwhile. `filled` runs once new ones are in.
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
        NSMutableArray<NSNumber *> *added = [NSMutableArray arrayWithCapacity:kPeriods + 1];
        for (NSUInteger period = 0; period < kPeriods; period++) {
            int64_t since = periodStart(period, now), ms = 0;
            for (SGPlay *play in plays) if (play.end >= since) ms += play.ms;
            [added addObject:@(ms)];
        }
        [added addObject:@(plays.count)];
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
        NSMutableArray<SGPlay *> *plays = [NSMutableArray array];
        NSUInteger files = 0;
        for (NSURL *url in urls) {
            NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
            NSArray<NSData *> *jsons = [url.pathExtension.lowercaseString isEqualToString:@"zip"] ? SGJSONFilesInZip(data) : (data ? @[data] : @[]);
            for (NSData *json in jsons) {
                NSArray<SGPlay *> *found = SGPlaysFromExport(json);
                if (!found) continue;
                files++;
                [plays addObjectsFromArray:found];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!files) {
                sg_importing = NO;
                [page.tableView reloadData];
                SGShowNotice(nil, SGL(@"No listening history found"), SGL(@"Pick the StreamingHistory_music or Streaming_History_Audio files of Spotify's data export, or the zip they came in."));
                return;
            }
            [SGListeningLog() merge:plays then:^(NSUInteger added) {
                sg_importing = NO;
                SGLog(@"stats: %lu plays in %lu files, %lu new", (unsigned long)plays.count, (unsigned long)files, (unsigned long)added);
                [page.tableView reloadData];
                SGShowNotice(nil, SGL(@"Imported"), files == 1
                               ? [NSString stringWithFormat:SGL(@"%@ added from 1 file, %lu skipped as already here."), playsText(added), (unsigned long)(plays.count - added)]
                               : [NSString stringWithFormat:SGL(@"%@ added from %lu files, %lu skipped as already here."), playsText(added), (unsigned long)files, (unsigned long)(plays.count - added)]);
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
            SGShowNotice(nil, SGL(@"Nothing to export"), SGL(@"No plays are recorded or imported yet."));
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
                    SGShowNotice(nil, SGL(@"Not exported"), SGL(@"The file could not be written."));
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Erase listening history?")
                                                                  message:SGL(@"Every play recorded on this phone and every one imported is deleted. Spotify's own history is untouched.")
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Erase") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [SGListeningLog() erase];
        [SGListeningChosenLog() erase];
        [page.tableView reloadData];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

#pragma mark - page

UIViewController *SGListeningStatsPage(void) {
    __block __weak SGModPage *weakPage;
    NSString *(^sumRead)(NSUInteger, NSString *(^)(int64_t)) = ^NSString *(NSUInteger i, NSString *(^read)(int64_t)) {
        NSArray<NSNumber *> *all = sums(^{ [weakPage readValues]; });
        return all ? read(all[i].longLongValue) : kLoading;
    };
    NSMutableArray<SGModRow *> *periods = [NSMutableArray array];
    for (NSUInteger i = 0; i < kPeriods; i++) {
        NSString *name = kPeriodNames[i];
        SGModRow *row = SGPageRow(name, ^UIViewController *{ return periodPage(name, periodStart(i, (int64_t)time(NULL))); });
        row.value = ^NSString *{ return sumRead(i, ^NSString *(int64_t ms) { return duration(ms); }); };
        [periods addObject:row];
    }

    SGModRow *import = SGWithSymbol(SGStatActionRow(@"Import Spotify's data export", nil,
                                                    ^NSString *{ return sg_importing ? @"Importing…" : nil; }, nil), @"square.and.arrow.down");
    SGModRow *exportRow = SGWithSymbol(SGStatActionRow(@"Export listening history",
                                                       @"Every play here, as a Streaming_History_Audio file that this page imports again",
                                                       ^NSString *{ return sg_exporting ? @"Exporting…" : nil; }, nil), @"square.and.arrow.up");
    SGModRow *erase = SGWithSymbol(SGActionRow(@"Erase listening history", nil, nil), @"trash");
    erase.color = SGRed();
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Listening stats" intro:nil sections:@[
        SGNotedSection(nil, @[SGSwitchRow(@"Record plays", nil, SGKeyListeningStats)],
                       @"A play counts once it has run 30 seconds, or half of a shorter track. Everything stays on this phone."),
        SGSection(nil, periods),
        SGNotedSection(nil, @[
            SGStatRow(@"Plays", ^NSString *{ return sumRead(kPeriods, ^NSString *(int64_t plays) { return [NSString stringWithFormat:@"%lld", plays]; }); }),
            import,
            exportRow,
        ], @"In Spotify's account privacy settings, ask for your data: the account data's StreamingHistory_music files, or the extended streaming history's Streaming_History_Audio files. Pick the JSON files or the zip they came in. Plays already here are skipped."),
        SGSection(nil, @[erase]),
    ] footer:nil];
    weakPage = page;
    import.action = ^{ pickExport(weakPage); };
    exportRow.action = ^{ exportHistory(weakPage); };
    erase.action = ^{ confirmErase(weakPage); };
    return page;
}
