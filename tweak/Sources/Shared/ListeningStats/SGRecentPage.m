// Recently played: every play in the log, the newest first, day by day; a tap plays the song again. The idea is
// michaelmelita1's (PR 199, his History: the songs really listened to, not those skipped over).
//
// The log can hold years of plays, so this is a table of its own and not SGModPage's rows: a row is made as it comes on
// screen, and Spotify is asked only for the covers of the rows on it, all of them at once and never while the list flies by.
#import "Core/SGCore.h"
#import "ListeningStats.h"
#import "SGPlayLog.h"
#import "Shared/Player/SGPlace.h"
#import "Shared/SpotifyMetadata/SGShowCover.h"
#import "Shared/SpotifyMetadata/SGSongCovers.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"
#import "StatsPages.h"

static const CGFloat kCover = 40, kCoverGap = 12;

@interface SGRecentPage : SGPage
@end

@implementation SGRecentPage {
    NSArray<SGPlayDay *> *_days;   // nil until they are read
    NSDictionary<NSString *, NSString *> *_addresses;
    NSUInteger _changes;           // of the log, when they were read
    BOOL _others, _reading, _off;
    int64_t _today;                // the day they were read on, by the phone's time zone then
    UIView *_note;                 // over the plays while none are written down
    NSMutableDictionary<NSString *, id> *_pictures;   // each song's cover by its address, NSNull for one without
    BOOL _asking, _coming;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Recently played");
    _pictures = [NSMutableDictionary dictionary];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(logChanged) name:SGPlayLogChanged object:nil];
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _off = !SGEnabled(SGKeyListeningStats);
    [self read];
    [self showNote];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (_note) SGFitNote(self.tableView, _note, 24, 4);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

#pragma mark - the plays

// A play recorded, an import that ends or other devices' plays that come in while the list is in sight.
- (void)logChanged {
    if (self.viewIfLoaded.window) [self read];
}

- (void)read {
    SGPlayLog *log = SGListeningLog();
    BOOL others = SGListeningCountsOthers();
    NSCalendar *calendar = SGTimesCalendar();
    int64_t today = (int64_t)[calendar startOfDayForDate:NSDate.date].timeIntervalSince1970;
    if (_reading || (_days && _changes == log.changes && _others == others && _today == today)) return;
    _reading = YES;
    _changes = log.changes;
    _others = others;
    _today = today;
    __weak SGRecentPage *weakSelf = self;
    [log withPlays:^(NSArray<SGPlay *> *plays) {
        NSArray<SGPlayDay *> *days = SGPlaysByDay(plays, calendar);
        NSDictionary<NSString *, NSString *> *addresses = SGSongAddresses(plays);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf show:days addresses:addresses]; });
    }];
}

- (void)show:(NSArray<SGPlayDay *> *)days addresses:(NSDictionary<NSString *, NSString *> *)addresses {
    _reading = NO;
    _days = days;
    _addresses = addresses;
    [self showNote];
    [self.tableView reloadData];
    [self read];   // again if the log changed meanwhile
}

static NSString *const kOffNote = @"Recording is off. To add new plays, turn on Record plays in Listening stats.";

- (void)showNote {
    BOOL shows = _off && _days.count;
    if (shows == (_note != nil)) return;
    _note = shows ? SGNote(kOffNote) : nil;
    self.tableView.tableHeaderView = _note;
    [self.view setNeedsLayout];
}

- (SGPlay *)playAt:(NSIndexPath *)path {
    return _days.count ? _days[(NSUInteger)path.section].plays[(NSUInteger)path.row] : nil;
}

- (NSString *)addressOf:(SGPlay *)play {
    return play.uri.length ? play.uri : play ? _addresses[SGSongKey(play)] : nil;
}

#pragma mark - covers

- (UIImage *)coverOf:(NSString *)address {
    NSURL *url = address ? _pictures[address] : nil;
    __block UIImage *cover = nil;
    if (![url isKindOfClass:NSURL.class]) return nil;
    __weak SGRecentPage *weakSelf = self;
    __block BOOL now = YES;
    SGSongCover(url, ^(UIImage *image) {
        if (now) cover = image;
        else [weakSelf putCover:image on:address];
    });
    now = NO;
    return cover;
}

- (void)putCover:(UIImage *)cover on:(NSString *)address {
    if (SGAccessibilityTextSize()) return;
    for (NSIndexPath *path in self.tableView.indexPathsForVisibleRows) {
        if (![[self addressOf:[self playAt:path]] isEqualToString:address]) continue;
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:path];
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        content.image = cover;
        cell.contentConfiguration = content;
    }
}

// Once for all the rows that come on screen together.
- (void)wantCovers {
    if (_coming || _asking) return;
    _coming = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_coming = NO;
        [self askForCovers];
    });
}

// One request at a time. After one that failed the next scroll asks again.
- (void)askForCovers {
    UITableView *table = self.tableView;
    if (_asking || SGAccessibilityTextSize() || !self.viewIfLoaded.window || table.decelerating) return;
    NSMutableOrderedSet<NSString *> *wanted = [NSMutableOrderedSet orderedSet];
    for (NSIndexPath *path in table.indexPathsForVisibleRows) {
        NSString *address = [self addressOf:[self playAt:path]];
        if ([address hasPrefix:@"spotify:track:"] && !_pictures[address]) [wanted addObject:address];
    }
    if (!wanted.count) return;
    _asking = YES;
    __weak SGRecentPage *weakSelf = self;
    SGSpotifyMetadata(SGMetadataRequest(wanted.array, @[@(SGMetadataTrack)]), ^(NSData *data, NSInteger status, NSError *error) {
        NSMutableDictionary<NSString *, NSURL *> *found = [NSMutableDictionary dictionary];
        if (status == 200) SGMetadataEach(data, ^(NSString *uri, uint64_t kind, NSArray<SGPBField *> *message) {
            NSString *picture = kind == SGMetadataTrack ? SGTrackCoverIn(message) : nil;
            if (picture) found[uri] = SGSongCoverURL(picture);
        });
        else SGLog(@"stats: no covers, status %ld, %@", (long)status, SGErrorCode(error));
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf take:found for:status == 200 ? wanted.array : nil]; });
    });
}

- (void)take:(NSDictionary<NSString *, NSURL *> *)found for:(NSArray<NSString *> *)asked {
    _asking = NO;
    if (!asked) return;
    for (NSString *address in asked) {
        _pictures[address] = found[address] ?: NSNull.null;
        UIImage *cover = [self coverOf:address];
        if (cover) [self putCover:cover on:address];
    }
    [self askForCovers];   // for the rows that came meanwhile
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    [super tableView:table willDisplayCell:cell forRowAtIndexPath:path];
    if (!table.decelerating) [self wantCovers];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self wantCovers];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView { [self wantCovers]; }
- (void)scrollViewDidScrollToTop:(UIScrollView *)scrollView { [self wantCovers]; }

#pragma mark - the table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return (NSInteger)MAX(_days.count, 1u); }

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _days.count ? (NSInteger)_days[(NSUInteger)section].plays.count : 1;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return _days.count ? SGSectionHeaderAsIs(table, SGStatsDay(_days[(NSUInteger)section].start)) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return _days.count ? SGSectionHeaderHeight() : SGSectionGap;
}

// What to do about a log with nothing in it.
- (NSString *)emptyNote {
    return !_days || _days.count ? nil : SGL(_off ? kOffNote : @"Songs you play appear here after 30 seconds, or after half of a shorter track. Everything stays on this phone.");
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    NSString *note = self.emptyNote;
    return note ? SGSectionFooter(table, note) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    NSString *note = self.emptyNote;
    return note ? SGSectionFooterHeight(table, note) : CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SGPlay *play = [self playAt:path];
    if (!play) {
        UITableViewCell *cell = SGDequeueCell(table, @"none");
        SGFillCell(cell, SGL(_days ? @"No plays are recorded or imported yet." : SGStatsLoading), nil, SGGrey(), nil);
        return cell;
    }
    UITableViewCell *cell = SGDequeueCell(table, @"play");
    BOOL large = SGAccessibilityTextSize();
    NSString *time = SGStatsTime(play.end), *address = [self addressOf:play];
    SGFillCell(cell, play.title, large ? [NSString stringWithFormat:@"%@\n%@", play.artist, time] : play.artist, address ? nil : SGGrey(), nil);
    // Text that large has the row to itself.
    if (!large) {
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        // Larger than the phone's own size, a title needs the second line.
        BOOL larger = UIContentSizeCategoryCompareToCategory(self.traitCollection.preferredContentSizeCategory, UIContentSizeCategoryLarge) == NSOrderedDescending;
        content.textProperties.numberOfLines = larger ? 2 : 1;
        content.secondaryTextProperties.numberOfLines = 1;
        content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(8, 16, 8, 16);
        content.image = [self coverOf:address] ?: SGNoSongCover();
        content.imageProperties.maximumSize = content.imageProperties.reservedLayoutSize = CGSizeMake(kCover, kCover);
        content.imageProperties.cornerRadius = 4;
        content.imageProperties.accessibilityIgnoresInvertColors = YES;
        content.imageToTextPadding = kCoverGap;
        cell.contentConfiguration = content;
        cell.accessoryView = SGValueLabel(time);
        SGSeparatorFrom(cell, 16 + kCover + kCoverGap);
    }
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityTraits = UIAccessibilityTraitButton;
    cell.accessibilityLabel = [@[play.title, play.artist, time] componentsJoinedByString:@", "];
    return cell;
}

- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path { return _days.count > 0; }

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    SGPlay *play = [self playAt:path];
    if (!play) return;
    NSString *address = [self addressOf:play];
    if (!address) SGShowNotice(self, play.title, SGL(@"Spotify's data export has no link for this song, so it cannot play from here. Search for it in Spotify."));
    else if (!SGPlaySong(address)) SGLog(@"stats: a song of the list does not play, the player is not there");
}

@end

UIViewController *SGListeningRecentPage(void) { return [SGRecentPage new]; }
