// ListeningStats.h says what Listening stats is. This is its page: the switch, a row per period opening
// its tops with the places they had before, the export picked and merged in, the log shared as an export of its own, and the log erased.
// Built from SGModPage's rows, so it looks the same under either look.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "ListeningStats.h"
#import "SGPlayLog.h"
#import "SGPlacesChart.h"
#import "SGStats.h"

static const int64_t kDay = 86400;

static NSString *duration(int64_t ms) {
    int64_t minutes = ms / 60000;
    if (minutes < 60) return [NSString stringWithFormat:@"%lld min", minutes];
    return [NSString stringWithFormat:@"%lld h %lld min", minutes / 60, minutes % 60];
}

static NSString *playsText(NSUInteger plays) {
    return [NSString stringWithFormat:SGL(plays == 1 ? @"%lu play" : @"%lu plays"), (unsigned long)plays];
}

// "↑ 3   12 plays": the places gained or lost since the first of the days, before the plays.
static NSAttributedString *movedText(SGStatEntry *entry, NSString *plays) {
    NSUInteger was = entry.places.firstObject.unsignedIntegerValue, is = entry.places.lastObject.unsignedIntegerValue;
    UIFont *font = SGTitleFont();
    NSDictionary *gray = @{NSFontAttributeName: font, NSForegroundColorAttributeName: SGGrey()};
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    if (was != is) {
        if (was) {
            UIImage *arrow = [UIImage systemImageNamed:was > is ? @"arrow.up" : @"arrow.down"
                                     withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:font.pointSize - 2 weight:UIImageSymbolWeightBold]];
            [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:[NSTextAttachment textAttachmentWithImage:[arrow imageWithTintColor:SGGrey()]]]];
        }
        NSString *moved = was ? [NSString stringWithFormat:@"\u2009%lu", (unsigned long)(was > is ? was - is : is - was)] : SGL(@"New");
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:[moved stringByAppendingString:@"   "] attributes:gray]];
    }
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:plays attributes:gray]];
    return text;
}

static UITableViewCell *movedCell(UITableView *table, NSString *title, SGStatEntry *entry) {
    UITableViewCell *cell = SGDequeueCell(table, @"moved");
    NSString *plays = playsText(entry.plays), *moved = SGPlacesMove(entry);
    SGFillCell(cell, title, entry.detail, nil, nil);
    if (SGAccessibilityTextSize()) {
        // Under the title, as SGModPage puts a value at these sizes.
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        NSMutableAttributedString *under = [NSMutableAttributedString new];
        if (entry.detail.length) [under appendAttributedString:[[NSAttributedString alloc] initWithString:[entry.detail stringByAppendingString:@"\n"]
            attributes:@{NSFontAttributeName: SGSubtitleFont(), NSForegroundColorAttributeName: SGGrey()}]];
        [under appendAttributedString:movedText(entry, plays)];
        content.secondaryAttributedText = under;
        cell.contentConfiguration = content;
    } else {
        UILabel *label = [UILabel new];
        label.attributedText = movedText(entry, plays);
        [label sizeToFit];
        cell.accessoryView = label;
    }
    cell.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    NSMutableArray<NSString *> *spoken = [NSMutableArray arrayWithObject:title];
    if (entry.detail.length) [spoken addObject:entry.detail];
    [spoken addObject:plays];
    if (moved) [spoken addObject:moved];
    cell.accessibilityLabel = [spoken componentsJoinedByString:@", "];
    return cell;
}

static SGModSection *topSection(NSString *title, NSArray<SGStatEntry *> *entries, BOOL moves) {
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    [entries enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
        NSString *plays = playsText(entry.plays), *name = [NSString stringWithFormat:@"%lu. %@", (unsigned long)i + 1, entry.name];
        // With a value too, the page's tick would write that over the arrow.
        SGModRow *row = SGStatRow(name, moves ? nil : ^NSString *{ return plays; });
        row.subtitle = entry.detail;
        if (moves) row.cell = ^UITableViewCell *(UITableView *table) { return movedCell(table, name, entry); };
        [rows addObject:row];
    }];
    if (!rows.count) [rows addObject:SGStatRow(@"Nothing yet", nil)];
    return SGSection(title, rows);
}

// In some languages a short month ends in a full stop of its own ("22. Nov.").
static NSString *endingInDay(NSString *text) { return [text stringByReplacingOccurrencesOfString:@".." withString:@"."]; }

// The chart of one of the three lists, picked over it; with too few plays for it, the day it starts.
static SGModSection *placesSection(SGStats *stats, int64_t length) {
    if (!stats.days) {
        SGModRow *row = SGStatRow(@"Ranking over time", nil);
        // The first whole day it is there.
        int64_t day = stats.daysFrom + kDay - 1;
        row.subtitle = endingInDay([NSString stringWithFormat:SGL(@"Available from %@."), SGPlacesDay(day, @[@((int64_t)time(NULL)), @(day)])]);
        row.subtitleTranslated = YES;
        return SGSection(nil, @[row]);
    }
    __block NSInteger list = 0;
    SGPlacesChart *chart = [[SGPlacesChart alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    void (^show)(void) = ^{
        [chart showEntries:list == 0 ? stats.tracks : list == 1 ? stats.artists : stats.albums days:stats.days];
    };
    NSArray<NSString *> *lists = stats.albums.count ? @[@"Tracks", @"Artists", @"Albums"] : @[@"Tracks", @"Artists"];
    SGModRow *pick = SGSegmentRow(@"Ranking over time", nil, lists, ^NSInteger { return list; }, ^(NSInteger index) {
        list = index;
        show();
    });
    SGModRow *drawn = SGStatRow(nil, nil);
    drawn.cell = ^UITableViewCell *(UITableView *table) {
        show();
        return chart;
    };
    NSString *note = !length ? SGL(@"Drag across the chart to see earlier days. Each day counts all plays up to it.")
        : endingInDay([NSString stringWithFormat:SGL(@"Drag across the chart to see earlier days. Each day counts the %lu days before it. Arrows show places gained or lost since %@."),
                                     (unsigned long)length, SGPlacesDay(stats.days[0].longLongValue, stats.days)]);
    return SGNotedSection(nil, @[pick, drawn], note);
}

static NSString *const kLoading = @"Loading…";

// The rest comes in under the two rows the page opens with, so none of its rows moves.
static NSArray<SGModSection *> *periodSections(SGStats *stats, int64_t length) {
    NSString *time = stats ? duration(stats.ms) : kLoading, *plays = stats ? [NSString stringWithFormat:@"%lu", (unsigned long)stats.plays] : kLoading;
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObject:SGSection(nil, @[
        SGStatRow(@"Listening time", ^NSString *{ return time; }),
        SGStatRow(@"Plays", ^NSString *{ return plays; }),
    ])];
    if (!stats) return sections;
    // The first day of all time has next to nothing to compare with.
    BOOL moves = stats.days && length;
    if (stats.tracks.count) [sections addObject:placesSection(stats, length)];
    [sections addObjectsFromArray:@[
        topSection(@"Top tracks", stats.tracks, moves),
        topSection(@"Top artists", stats.artists, moves),
        topSection(@"Top albums", stats.albums, moves),
    ]];
    return sections;
}

// What a period's page showed last, kept while no play came in since, for ten minutes: by then plays may have passed out of it.
@interface SGKeptStats : NSObject
@property (nonatomic) SGStats *stats;
@property (nonatomic) NSUInteger changes;
@property (nonatomic) int64_t at;
@end

@implementation SGKeptStats
@end

static UIViewController *periodPage(NSString *title, int64_t length) {
    static NSMutableDictionary<NSNumber *, SGKeptStats *> *kept;
    if (!kept) kept = [NSMutableDictionary dictionary];
    SGPlayLog *log = SGListeningLog();
    int64_t now = (int64_t)time(NULL);
    SGKeptStats *last = kept[@(length)];
    if (last.changes != log.changes || llabs(now - last.at) > 600) last = nil;
    SGModPage *page = [[SGModPage alloc] initWithTitle:title intro:nil sections:periodSections(last.stats, length) footer:nil];
    if (last) return page;
    SGKeptStats *next = [SGKeptStats new];
    next.changes = log.changes;
    next.at = now;
    __weak SGModPage *weakPage = page;
    [log withPlays:^(NSArray<SGPlay *> *plays) {
        next.stats = SGStatsOver(plays, length, now, 25);
        dispatch_async(dispatch_get_main_queue(), ^{
            kept[@(length)] = next;
            [weakPage replaceSettingsSections:periodSections(next.stats, length)];
        });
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
                SGShowNotice(nil, SGL(@"No listening history found"), SGL(@"Pick the StreamingHistory_music or Streaming_History_Audio files of Spotify's data export, or the zip they came in."));
                return;
            }
            [SGListeningLog() merge:read then:^(NSUInteger added) {
                sg_importing = NO;
                SGLog(@"stats: %lu plays in %lu files, %lu new", (unsigned long)plays, (unsigned long)files, (unsigned long)added);
                [page.tableView reloadData];
                SGShowNotice(nil, SGL(@"Imported"), files == 1
                               ? [NSString stringWithFormat:SGL(@"%@ added from 1 file, %lu skipped as already here."), playsText(added), (unsigned long)(plays - added)]
                               : [NSString stringWithFormat:SGL(@"%@ added from %lu files, %lu skipped as already here."), playsText(added), (unsigned long)files, (unsigned long)(plays - added)]);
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
        SGListeningForgetPlay();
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
        SGModRow *row = SGPageRow(name, ^UIViewController *{ return periodPage(name, kPeriodDays[i]); });
        row.value = ^NSString *{ return sumRead(i, ^NSString *(int64_t ms) { return duration(ms); }); };
        [periods addObject:row];
    }

    SGModRow *import = SGWithSymbol(SGStatActionRow(@"Import Spotify's data export", nil,
                                                    ^NSString *{ return sg_importing ? @"Importing…" : nil; }, nil), @"square.and.arrow.down");
    import.info = @"In Spotify's account privacy settings, ask for your data: the account data's StreamingHistory_music files, or the extended streaming history's Streaming_History_Audio files. Pick the JSON files or the zip they came in. Plays already here are skipped.";
    SGModRow *exportRow = SGWithSymbol(SGStatActionRow(@"Export listening history",
                                                       @"Every play here, as a Streaming_History_Audio file that this page imports again",
                                                       ^NSString *{ return sg_exporting ? @"Exporting…" : nil; }, nil), @"square.and.arrow.up");
    SGModRow *erase = SGWithSymbol(SGEraseRow(@"Erase listening history", nil, nil), @"trash");
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Listening stats" intro:nil sections:@[
        SGNotedSection(nil, @[SGSwitchRow(@"Record plays", nil, SGKeyListeningStats)],
                       @"A play counts once it has run 30 seconds, or half of a shorter track. Everything stays on this phone."),
        SGSection(nil, periods),
        SGSection(nil, @[
            SGStatRow(@"Plays", ^NSString *{ return sumRead(kPeriods, ^NSString *(int64_t plays) { return [NSString stringWithFormat:@"%lld", plays]; }); }),
            import,
            exportRow,
        ]),
        SGSection(nil, @[erase]),
    ] footer:nil];
    weakPage = page;
    import.action = ^{ pickExport(weakPage); };
    exportRow.action = ^{ exportHistory(weakPage); };
    erase.action = ^{ confirmErase(weakPage); };
    return page;
}
