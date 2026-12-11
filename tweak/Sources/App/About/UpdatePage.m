// What the Updates row opens: where this build stands against GitHub's releases, and the changelog of
// every release newer than it -- a section per release and heading, a row per line, each opening the
// commit it came from. Everything here is read out of what the last check stored (Update.m), so the
// page draws whatever is known the moment it opens and asks GitHub only if the six hours are up.
// A check that lands rebuilds it where it stands, which is what makes Check now worth having: the
// changelog of a release nobody had heard of a second ago fills the page in without leaving it.
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "About.h"

// A row of this page: a line of a changelog, or one of the three at the top that do something.
@interface SGUpdateRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic, copy) NSString *key;              // a switch row, on until it is switched off
@property (nonatomic, copy) NSString *(^value)(void);   // read out on the right, again once a second
@property (nonatomic, copy) void (^action)(void);
@end

@interface SGUpdateGroup : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, copy) NSArray<SGUpdateRow *> *rows;
@end

@implementation SGUpdateRow
@end

@implementation SGUpdateGroup
@end

static SGUpdateRow *linkRow(NSString *title, NSString *subtitle, NSString *symbol, NSString *url) {
    SGUpdateRow *row = [SGUpdateRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.symbol = symbol;
    row.action = ^{ SGOpenURL(url); };
    return row;
}

static SGUpdateGroup *group(NSString *title, NSArray<SGUpdateRow *> *rows) {
    SGUpdateGroup *section = [SGUpdateGroup new];
    section.title = title;
    section.rows = rows;
    return section;
}

// "2026-09-18T17:25:02Z" written out, and the empty string for a release GitHub never dated. Every
// word of the mod's is English, so the month is too, whatever the phone is set to.
static NSString *dateInWords(NSString *published, NSString *format) {
    static NSISO8601DateFormatter *reader;
    static NSDateFormatter *writer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reader = [NSISO8601DateFormatter new];
        writer = [NSDateFormatter new];
        writer.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    NSDate *date = published.length ? [reader dateFromString:published] : nil;
    if (!date) return @"";
    writer.dateFormat = format;
    return [writer stringFromDate:date];
}

static NSString *shortDate(NSString *published) {   // 18 Sep 2026
    return dateInWords(published, @"d MMM yyyy");
}

static NSString *longDate(NSString *published) {    // 18 September 2026
    return dateInWords(published, @"d MMMM yyyy");
}

#pragma mark - the page

@interface SGUpdatePageController : SGPage
@end

@implementation SGUpdatePageController {
    NSArray<SGUpdateGroup *> *_groups;
    UIView *_intro;
    NSTimer *_ticker;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Updates");
    _groups = [self build];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(checkLanded)
                                               name:SGUpdateCheckedNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_ticker invalidate];
}

// The releases whose changelog this page shows: everything newer than the build, newest first.
// Nothing newer means the build is the newest release, and its own notes are what there is to read.
static NSArray<SGUpdateRelease *> *releasesToShow(void) {
    NSArray<SGUpdateRelease *> *releases = SGUpdateReleases();
    NSMutableArray<SGUpdateRelease *> *shown = [NSMutableArray array];
    for (SGUpdateRelease *release in releases) {
        if (!SGUpdateIsNewer(release.version)) break;
        [shown addObject:release];
    }
    if (!shown.count && releases.firstObject) [shown addObject:releases.firstObject];
    return shown;
}

- (NSString *)introText {
    SGUpdateRelease *newest = SGUpdateNewestRelease();
    if (!newest) return SGUpdateChecked()
        ? [NSString stringWithFormat:SGL(@"This build is %s. GitHub has no newer release."), SG_VERSION]
        : [NSString stringWithFormat:SGL(@"This build is %s. Nothing has been asked of GitHub yet."), SG_VERSION];
    NSString *date = longDate(newest.date);
    if (SGUpdateVersion())
        return date.length
            ? [NSString stringWithFormat:SGL(@"%@ came out on %@, and this build is %s. Everything in between is below."), newest.version, date, SG_VERSION]
            : [NSString stringWithFormat:SGL(@"%@ is out, and this build is %s. Everything in between is below."), newest.version, SG_VERSION];
    return date.length
        ? [NSString stringWithFormat:SGL(@"This build, %s, is GitHub's newest release; it came out on %@. What went into it is below."), SG_VERSION, date]
        : [NSString stringWithFormat:SGL(@"This build, %s, is GitHub's newest release; it is out. What went into it is below."), SG_VERSION];
}

// The three rows at the top, then a section per release and heading: "0.19.0 · Features".
- (NSArray<SGUpdateGroup *> *)build {
    NSMutableArray<SGUpdateGroup *> *groups = [NSMutableArray array];
    SGUpdateRow *check = [SGUpdateRow new];
    check.title = SGL(@"Check now");
    check.symbol = @"arrow.clockwise";
    check.value = ^NSString *{ return SGL(SGUpdateStatus()); };
    check.action = ^{ SGCheckForUpdate(YES); };
    NSMutableArray<SGUpdateRow *> *top = [NSMutableArray arrayWithObject:check];
    SGUpdateRelease *newest = SGUpdateNewestRelease();
    if (SGUpdateVersion() && newest.url.length)
        [top addObject:linkRow([NSString stringWithFormat:SGL(@"Get %@"), newest.version],
                               SGL(newest.prerelease ? @"A beta, on GitHub with its .deb" : @"The release on GitHub, where its .deb is"),
                               @"arrow.down.circle", newest.url)];
    if (SGRepoURL) [top addObject:linkRow(SGL(@"All releases"), SGL(@"Every version, this one and the ones before it"),
                           @"clock.arrow.circlepath", [SGRepoURL stringByAppendingString:@"/releases"])];
    [groups addObject:group(nil, top)];

    SGUpdateRow *notice = [SGUpdateRow new];
    notice.title = SGL(@"Auto check updates");
    notice.symbol = @"bell";
    notice.key = SGKeyUpdateNotice;
    [groups addObject:group(nil, @[notice])];

    for (SGUpdateRelease *release in releasesToShow()) {
        NSMutableArray<NSString *> *kinds = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSMutableArray<SGUpdateRow *> *> *byKind = [NSMutableDictionary dictionary];
        for (SGUpdateChange *change in release.changes) {
            NSMutableArray<SGUpdateRow *> *rows = byKind[change.kind];
            if (!rows) {
                rows = [NSMutableArray array];
                byKind[change.kind] = rows;
                [kinds addObject:change.kind];
            }
            SGUpdateRow *row = [SGUpdateRow new];
            row.title = change.text;
            if (change.url.length) row.action = ^{ SGOpenURL(change.url); };
            [rows addObject:row];
        }
        NSString *date = shortDate(release.date);
        if (!kinds.count) {
            SGUpdateRow *empty = [SGUpdateRow new];
            empty.title = SGL(@"Nothing written down");
            empty.subtitle = release.url.length ? SGL(@"Tap to read the release on GitHub") : nil;
            if (release.url.length) empty.action = ^{ SGOpenURL(release.url); };
            [groups addObject:group([NSString stringWithFormat:@"%@%@", release.version,
                                     date.length ? [@" · " stringByAppendingString:date] : @""], @[empty])];
            continue;
        }
        [kinds enumerateObjectsUsingBlock:^(NSString *kind, NSUInteger i, BOOL *stop) {
            // The date goes on the first heading of a release, so several releases read as dated blocks.
            NSString *title = [NSString stringWithFormat:@"%@ · %@%@", release.version, SGL(kind),
                               i == 0 && date.length ? [@" · " stringByAppendingString:date] : @""];
            [groups addObject:group(title, byKind[kind])];
        }];
    }
    return groups;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _intro = SGNote([self introText]);
    self.tableView.tableHeaderView = _intro;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _intro, 24, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    // Only the status reads out on the right, and only it moves on its own while the page is open;
    // it is written into the cell so that a reload never lands under a tap.
    [_ticker invalidate];
    _ticker = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(readStatus) userInfo:nil repeats:YES];
    _ticker.tolerance = 0.1;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_ticker invalidate];
    _ticker = nil;
}

- (void)readStatus {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        SGUpdateRow *row = [self rowAt:[self.tableView indexPathForCell:cell]];
        UILabel *label = (UILabel *)cell.accessoryView;
        if (!row.value || ![label isKindOfClass:UILabel.class]) continue;
        label.text = row.value();
        [label sizeToFit];
        [cell setNeedsLayout];
    }
}

// A check that lands may have brought a release nobody had heard of: the whole page is built again,
// intro and all, and faded in where it stands.
- (void)checkLanded {
    _groups = [self build];
    UILabel *note = (UILabel *)_intro.subviews.firstObject;
    note.text = [self introText];
    [self.view setNeedsLayout];
    [UIView transitionWithView:self.tableView duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self.tableView reloadData]; } completion:nil];
}

- (SGUpdateRow *)rowAt:(NSIndexPath *)path {
    if (!path) return nil;
    return _groups[(NSUInteger)path.section].rows[(NSUInteger)path.row];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return (NSInteger)_groups.count;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_groups[(NSUInteger)section].rows.count;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    NSString *title = _groups[(NSUInteger)section].title;
    return title ? SGSectionHeaderAsIs(table, title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return _groups[(NSUInteger)section].title ? SGSectionHeaderHeight() : SGSectionGap;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    NSString *footer = _groups[(NSUInteger)section].footer;
    return footer ? SGSectionFooter(table, footer) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    NSString *footer = _groups[(NSUInteger)section].footer;
    return footer ? SGSectionFooterHeight(table, footer) : CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SGUpdateRow *row = [self rowAt:path];
    UITableViewCell *cell = SGDequeueCell(table, row.symbol ? @"tiled" : @"line");
    SGFillCell(cell, row.title, row.subtitle, nil, nil);
    if (row.symbol) {
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        content.image = SGTileImage(row.symbol);
        content.imageToTextPadding = 14;
        cell.contentConfiguration = content;
    }
    cell.separatorInset = UIEdgeInsetsMake(0, row.symbol ? 58 : 16, 0, 0);
    if (row.key) {
        UISwitch *toggle = [UISwitch new];
        toggle.onTintColor = SGGreen();
        toggle.on = SGEnabled(row.key);
        toggle.accessibilityLabel = row.title;
        [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (row.value) {
        UILabel *label = [UILabel new];
        label.font = SGCappedFont(SGTitleFont(), 18);   // beside the title, which keeps its room
        label.textColor = SGGrey();
        label.text = row.value();
        [label sizeToFit];
        cell.accessoryView = label;
    }
    cell.selectionStyle = row.action ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessibilityTraits = row.action ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText;
    return cell;
}

// The switch is read by the cell it sits in, since a rebuilt page moves the rows under it.
- (void)toggled:(UISwitch *)toggle {
    UIView *view = toggle;
    while (view && ![view isKindOfClass:UITableViewCell.class]) view = view.superview;
    SGUpdateRow *row = [self rowAt:[self.tableView indexPathForCell:(UITableViewCell *)view]];
    if (row.key) SGSetEnabled(row.key, toggle.on);
}

- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path {
    return [self rowAt:path].action != nil;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    SGUpdateRow *row = [self rowAt:path];
    if (row.action) row.action();
    // Check now goes gray to "checking…" the moment it is tapped rather than on the next tick.
    if (row.value) [self readStatus];
}

@end

UIViewController *SGUpdatePage(void) {
    // Opening the page counts as asking, but the six hours still hold: Check now is the way past them.
    SGCheckForUpdate(NO);
    return [SGUpdatePageController new];
}
