// The page of one period: its time and plays beside those of the period before, when in the day and the week they were, and
// the top tracks, artists or albums, one list at a time, with the places they had before.
#import "Core/SGCore.h"
#import "ListeningStats.h"
#import "SGBarsChart.h"
#import "SGPlacesChart.h"
#import "SGPlayLog.h"
#import "StatsPages.h"

static const int64_t kDay = 86400;
enum { kTop = 25 };

// What a page showed last, kept while no play came in since and the day is the same, for ten minutes.
@interface SGPeriodSums : NSObject
@property (nonatomic) SGStats *stats;
@property (nonatomic) SGTimes *times;
@property (nonatomic) NSUInteger changes;
@property (nonatomic) int64_t at;
@property (nonatomic) SGSpan span;
@property (nonatomic) BOOL byTime;
@end

@implementation SGPeriodSums
@end

typedef NS_ENUM(NSInteger, SGWhenKind) { SGWhenParts, SGWhenWeekdays, SGWhenHours };

@interface SGPeriodPage : SGModPage
@end

@implementation SGPeriodPage {
    NSInteger _days;
    int64_t _first, _last;   // the days picked, any second of each
    int64_t _oldest;         // the first play on record, 0 while it is not known; no day before it can be picked
    NSInteger _list;         // tracks, artists or albums
    NSInteger _when;         // into -whens
    SGPeriodSums *_sums;
    NSUInteger _asked;       // an answer to an earlier question is dropped
    SGBarsChart *_bars;
    SGPlacesChart *_places;
    NSArray<UITableViewCell *> *_pickers;
}

- (instancetype)initWithTitle:(NSString *)title days:(NSInteger)days {
    static int64_t first, last;   // the last pick, until Spotify closes
    if (!(self = [super initWithTitle:title intro:nil sections:@[] footer:nil])) return nil;
    _days = days;
    _bars = [SGBarsChart new];
    _places = [SGPlacesChart new];
    if (days == SGStatsPickedDates) {
        int64_t now = (int64_t)time(NULL);
        if (!first) first = now - 29 * kDay, last = now;
        _first = first;
        _last = last;
        __weak SGPeriodPage *weakSelf = self;
        void (^picked)(int64_t *, int64_t) = ^(int64_t *which, int64_t day) {
            SGPeriodPage *page = weakSelf;
            if (!page) return;
            *which = day;
            // The other one moves along when they would pass each other.
            if (first > last) *(which == &first ? &last : &first) = day;
            page->_first = first;
            page->_last = last;
            [page fitPickers];
            [page add];
        };
        _pickers = @[pickerCell(@"From", ^(int64_t day) { picked(&first, day); }), pickerCell(@"To", ^(int64_t day) { picked(&last, day); })];
        [self fitPickers];
    }
    [self replaceSettingsSections:self.sections];
    [self add];
    return self;
}

#pragma mark - the dates

static const NSInteger kPickerTag = 0x5344;

static UITableViewCell *pickerCell(NSString *title, void (^picked)(int64_t day)) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = SGCardBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    SGSeparatorFrom(cell, 16);
    UILabel *label = [UILabel new];
    label.text = SGL(title);
    label.textColor = UIColor.whiteColor;
    label.numberOfLines = 0;
    label.isAccessibilityElement = NO;   // the picker says it
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIDatePicker *picker = [UIDatePicker new];
    picker.tag = kPickerTag;
    picker.datePickerMode = UIDatePickerModeDate;
    picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    picker.locale = SGStatsLocale();
    picker.calendar = SGTimesCalendar();
    picker.tintColor = SGAccentMark();
    picker.accessibilityLabel = label.text;
    [picker setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    __weak UIDatePicker *weakPicker = picker;
    [picker addAction:[UIAction actionWithHandler:^(UIAction *action) { picked((int64_t)weakPicker.date.timeIntervalSince1970); }] forControlEvents:UIControlEventValueChanged];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[label, picker]];
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:stack];
    NSLayoutConstraint *foot = [stack.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8];
    foot.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
        [stack.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-16],
        foot,
    ]];
    return cell;
}

static UITableViewCell *fittedPicker(UITableViewCell *cell) {
    UIStackView *stack = cell.contentView.subviews.firstObject;
    BOOL large = SGAccessibilityTextSize();
    ((UILabel *)stack.arrangedSubviews.firstObject).font = SGTitleFont();
    stack.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    stack.alignment = large ? UIStackViewAlignmentLeading : UIStackViewAlignmentCenter;
    return cell;
}

- (void)fitPickers {
    int64_t shown[] = {MAX(_first, _oldest), MAX(_last, _oldest)};
    for (NSUInteger i = 0; i < 2; i++) {
        UIDatePicker *picker = [_pickers[i] viewWithTag:kPickerTag];
        picker.maximumDate = NSDate.date;
        if (_oldest) picker.minimumDate = [SGTimesCalendar() startOfDayForDate:[NSDate dateWithTimeIntervalSince1970:_oldest]];
        picker.date = [NSDate dateWithTimeIntervalSince1970:shown[i]];
    }
}

#pragma mark - adding up

- (SGSpan)span {
    int64_t now = (int64_t)time(NULL);
    return _days == SGStatsPickedDates ? SGSpanOfDays(MAX(_first, _oldest), MAX(_last, _oldest), SGTimesCalendar()) : SGSpanOfPastDays(_days, now, SGTimesCalendar());
}

// What is on the page stays there until the new sums are in.
- (void)add {
    static NSMutableDictionary<NSString *, SGPeriodSums *> *kept;
    if (!kept) kept = [NSMutableDictionary dictionary];
    SGPlayLog *log = SGListeningLog();
    int64_t now = (int64_t)time(NULL);
    BOOL byTime = SGHidden(SGKeyStatsByTime), picks = _days == SGStatsPickedDates;
    NSString *key = picks ? nil : [NSString stringWithFormat:@"%ld %d", (long)_days, byTime];
    SGSpan span = self.span;
    SGPeriodSums *last = key ? kept[key] : nil;
    if (last && last.changes == log.changes && last.span.from == span.from && llabs(now - last.at) <= 600) {
        _asked++;
        [self show:last];
        return;
    }
    SGPeriodSums *next = [SGPeriodSums new];
    next.changes = log.changes;
    next.at = now;
    next.span = span;
    next.byTime = byTime;
    NSUInteger asked = ++_asked;
    // A chart of places is there for the periods of a week and more.
    int64_t length = picks || _days == 1 ? -1 : _days;
    NSCalendar *calendar = SGTimesCalendar();
    __weak SGPeriodPage *weakSelf = self;
    [log withPlays:^(NSArray<SGPlay *> *plays) {
        next.stats = SGStatsOver(plays, length, span, now, kTop, byTime);
        next.times = SGTimesOver(plays, span, now, calendar);
        int64_t oldest = INT64_MAX;
        if (picks) for (SGPlay *play in plays) oldest = MIN(oldest, play.end);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (key) kept[key] = next;
            SGPeriodPage *page = weakSelf;
            if (!page || page->_asked != asked) return;
            if (picks && oldest != INT64_MAX) {
                page->_oldest = oldest;
                [page fitPickers];
                if (page.span.from != span.from || page.span.to != span.to) return [page add];
            }
            [page show:next];
        });
    }];
}

- (void)show:(SGPeriodSums *)sums {
    _sums = sums;
    if (_list == 2 && !sums.stats.albums.count) _list = 0;
    // A date picker can be open over the first card.
    [self replaceSettingsSections:self.sections keeping:_pickers ? 1 : 0];
}

#pragma mark - the sections

// "5h 49m" on the right, and "4h 10m in the 7 days before" under the title. At the accessibility sizes, where both are under
// it, the first comes first.
- (SGModRow *)totalRow:(NSString *)title value:(NSString *)value before:(NSString *)before {
    NSString *under = nil;
    if (_sums.times.compared) {
        NSInteger days = SGSpanDays(_sums.span, _sums.at, SGTimesCalendar());
        under = days == 1 && _sums.span.to > _sums.at ? [NSString stringWithFormat:SGL(@"%@ yesterday by this time"), before]
            : days == 1 ? [NSString stringWithFormat:SGL(@"%@ on the day before"), before]
            : [NSString stringWithFormat:SGL(@"%@ in the %lu days before"), before, (unsigned long)days];
    }
    BOOL large = SGAccessibilityTextSize();
    NSString *shown = large && under ? [NSString stringWithFormat:@"%@\n%@", value, under] : value;
    SGModRow *row = SGStatRow(title, ^NSString *{ return shown; });
    if (large || !under) return row;
    row.subtitle = under;
    row.subtitleTranslated = YES;
    return row;
}

- (NSArray<SGModSection *> *)sections {
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];
    if (_pickers) {
        SGModRow *from = SGStatRow(@"From", nil), *to = SGStatRow(@"To", nil);
        NSArray<UITableViewCell *> *cells = _pickers;
        from.cell = ^UITableViewCell *(UITableView *table) { return fittedPicker(cells[0]); };
        to.cell = ^UITableViewCell *(UITableView *table) { return fittedPicker(cells[1]); };
        [sections addObject:SGSection(nil, @[from, to])];
    }
    SGStats *stats = _sums.stats;
    SGTimes *times = _sums.times;
    [sections addObject:SGSection(nil, @[
        [self totalRow:@"Listening time" value:!stats ? SGStatsLoading : stats.ms || !stats.plays ? SGStatsDuration(stats.ms) : SGStatsNoTime before:SGStatsDuration(times.msBefore)],
        [self totalRow:@"Plays" value:stats ? SGStatsNumber(stats.plays) : SGStatsLoading before:SGStatsPlays(times.playsBefore)],
    ])];
    if (!stats.plays) return sections;
    if (stats.ms) [sections addObject:self.whenSection];
    [sections addObject:self.pickSection];
    SGModSection *places = self.placesSection;
    if (places) [sections addObject:places];
    [sections addObject:self.topSection];
    return sections;
}

#pragma mark - when

// The charts this period has: by weekday from two weeks on, and none but by hour for one day.
- (NSArray<NSNumber *> *)whens {
    SGTimes *times = _sums.times;
    if (times.parts.count < 2) return @[@(SGWhenHours)];
    if (times.step == SGStepDay && times.parts.count < 14) return @[@(SGWhenParts), @(SGWhenHours)];
    return @[@(SGWhenParts), @(SGWhenWeekdays), @(SGWhenHours)];
}

- (void)showBars {
    SGTimes *times = _sums.times;
    NSArray<NSNumber *> *whens = self.whens;
    SGWhenKind kind = whens[(NSUInteger)MIN(_when, (NSInteger)whens.count - 1)].integerValue;
    NSString *(^time)(int64_t) = ^NSString *(int64_t ms) { return SGStatsDuration(ms); }, *(^spoken)(int64_t) = ^NSString *(int64_t ms) { return SGStatsSpokenDuration(ms); };
    if (kind == SGWhenHours) {
        [_bars showBars:times.hours label:SGL(@"Listening time by hour") axis:^NSString *(NSUInteger hour) { return hour % 6 ? nil : SGStatsShortHour(hour); }
                   name:^NSString *(NSUInteger hour) { return SGStatsHour(hour); } written:time spoken:spoken];
    } else if (kind == SGWhenWeekdays) {
        NSArray<NSNumber *> *order = SGWeekdayOrder(SGTimesCalendar());
        NSMutableArray<NSNumber *> *bars = [NSMutableArray array];
        for (NSNumber *day in order) [bars addObject:times.weekdays[day.unsignedIntegerValue]];
        NSCalendar *calendar = SGTimesCalendar();
        calendar.locale = SGStatsLocale();
        NSArray<NSString *> *shorts = calendar.shortStandaloneWeekdaySymbols, *names = calendar.standaloneWeekdaySymbols;
        NSString *(^average)(NSString *) = ^NSString *(NSString *text) { return [NSString stringWithFormat:SGL(@"%@ on average"), text]; };
        [_bars showBars:bars label:SGL(@"Listening time by weekday") axis:^NSString *(NSUInteger i) { return shorts[order[i].unsignedIntegerValue]; }
                   name:^NSString *(NSUInteger i) { return names[order[i].unsignedIntegerValue]; }
                written:^NSString *(int64_t ms) { return average(time(ms)); } spoken:^NSString *(int64_t ms) { return average(spoken(ms)); }];
    } else {
        [_bars showBars:times.parts label:SGL(times.step == SGStepDay ? @"Listening time by day" : times.step == SGStepMonth ? @"Listening time by month" : @"Listening time by year")
                   axis:SGStatsPartAxis(times.step, times.starts) name:SGStatsPartName(times.step, times.starts) written:time spoken:spoken];
    }
}

- (SGModSection *)whenSection {
    NSArray<NSNumber *> *whens = self.whens;
    if (_when >= (NSInteger)whens.count) _when = 0;
    __weak SGPeriodPage *weakSelf = self;
    SGModRow *drawn = SGStatRow(nil, nil);
    SGBarsChart *bars = _bars;
    drawn.cell = ^UITableViewCell *(UITableView *table) {
        [weakSelf showBars];
        return bars;
    };
    NSString *note = @"Drag across the chart to read each bar.";
    if (whens.count == 1) return SGNotedSection(@"When you listen", @[drawn], note);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    SGStep step = _sums.times.step;
    for (NSNumber *when in whens) {
        [names addObject:when.integerValue == SGWhenHours ? @"Hours" : when.integerValue == SGWhenWeekdays ? @"Weekdays"
            : step == SGStepDay ? @"Days" : step == SGStepMonth ? @"Months" : @"Years"];
    }
    SGModRow *pick = SGSegmentRow(@"When you listen", nil, names, ^NSInteger { SGPeriodPage *page = weakSelf; return page ? page->_when : 0; }, ^(NSInteger index) {
        SGPeriodPage *page = weakSelf;
        if (!page) return;
        page->_when = index;
        [page showBars];
    });
    return SGNotedSection(nil, @[pick, drawn], note);
}

#pragma mark - the top lists

static NSString *const kListNames[] = {@"Top tracks", @"Top artists", @"Top albums"};

- (NSArray<SGStatEntry *> *)entries {
    SGStats *stats = _sums.stats;
    return _list == 0 ? stats.tracks : _list == 1 ? stats.artists : stats.albums;
}

- (SGModSection *)pickSection {
    __weak SGPeriodPage *weakSelf = self;
    NSArray<NSString *> *lists = _sums.stats.albums.count ? @[@"Tracks", @"Artists", @"Albums"] : @[@"Tracks", @"Artists"];
    SGModRow *pick = SGSegmentRow(@"Top lists", nil, lists, ^NSInteger { SGPeriodPage *page = weakSelf; return page ? page->_list : 0; }, ^(NSInteger index) {
        SGPeriodPage *page = weakSelf;
        if (!page) return;
        page->_list = index;
        // The dates, the totals and the bars stay, and so does this card with the finger on it.
        [page replaceSettingsSections:page.sections keeping:page->_pickers ? 4 : 3];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, SGL(kListNames[index]));
    });
    NSArray<NSString *> *orders = @[@"Plays", @"Listening time"];
    SGModRow *sort = SGMenuRow(@"Sort by", orders, ^NSString *{ return orders[SGHidden(SGKeyStatsByTime)]; }, ^(NSInteger index) {
        if (SGHidden(SGKeyStatsByTime) == (index == 1)) return;
        SGSetEnabled(SGKeyStatsByTime, index == 1);
        [weakSelf add];
    });
    return SGSection(nil, @[pick, sort]);
}

// In some languages a short month ends in a full stop of its own ("22. Nov.").
static NSString *endingInDay(NSString *text) { return [text stringByReplacingOccurrencesOfString:@".." withString:@"."]; }

// The value a list goes by, as its lines and the chart say it.
static NSString *(^written(BOOL byTime))(int64_t) {
    return ^NSString *(int64_t value) { return byTime ? SGStatsDuration(value) : SGStatsPlays((NSUInteger)value); };
}

// The chart of the list that is picked; with too few plays for it, the day it starts.
- (SGModSection *)placesSection {
    SGStats *stats = _sums.stats;
    if (!stats.days) {
        if (!stats.daysFrom) return nil;
        SGModRow *row = SGStatRow(@"Ranking over time", nil);
        // The first whole day it is there.
        int64_t day = stats.daysFrom + kDay - 1;
        row.subtitle = endingInDay([NSString stringWithFormat:SGL(@"Available from %@."), SGPlacesDay(day, @[@(_sums.at), @(day)])]);
        row.subtitleTranslated = YES;
        return SGSection(nil, @[row]);
    }
    SGPlacesChart *chart = _places;
    BOOL byTime = _sums.byTime;
    NSArray<SGStatEntry *> *entries = self.entries;
    SGModRow *drawn = SGStatRow(nil, nil);
    drawn.cell = ^UITableViewCell *(UITableView *table) {
        [chart showEntries:entries days:stats.days written:written(byTime)];
        return chart;
    };
    NSString *note = !_days ? SGL(@"Drag across the chart to see earlier days. Each day counts all plays up to it.")
        : endingInDay([NSString stringWithFormat:SGL(@"Drag across the chart to see earlier days. Each day counts the %lu days before it. Arrows show places gained or lost since %@."),
                                     (unsigned long)_days, SGPlacesDay(stats.days[0].longLongValue, stats.days)]);
    return SGNotedSection(@"Ranking over time", @[drawn], note);
}

// "↑ 3   " before a line's value: the places gained or lost since the first of the days.
static NSAttributedString *movedText(SGStatEntry *entry) {
    NSUInteger was = entry.places.firstObject.unsignedIntegerValue, is = entry.places.lastObject.unsignedIntegerValue;
    if (was == is) return nil;
    UIFont *font = SGTitleFont();
    NSDictionary *gray = @{NSFontAttributeName: font, NSForegroundColorAttributeName: SGGrey()};
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    if (was) {
        UIImage *arrow = [UIImage systemImageNamed:was > is ? @"arrow.up" : @"arrow.down"
                                 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:font.pointSize - 2 weight:UIImageSymbolWeightBold]];
        [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:[NSTextAttachment textAttachmentWithImage:[arrow imageWithTintColor:SGGrey()]]]];
    }
    NSString *moved = was ? [NSString stringWithFormat:@" %lu", (unsigned long)(was > is ? was - is : is - was)] : SGL(@"New");
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[moved stringByAppendingString:@"   "] attributes:gray]];
    return text;
}

- (SGModSection *)topSection {
    // The first day of all time has next to nothing to compare with.
    BOOL moves = _sums.stats.days && _days, byTime = _sums.byTime;
    SGStatKind kind = _list == 0 ? SGStatTrack : _list == 1 ? SGStatArtist : SGStatAlbum;
    NSMutableArray<SGModRow *> *rows = [NSMutableArray array];
    [self.entries enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
        NSString *name = [NSString stringWithFormat:@"%lu. %@", (unsigned long)i + 1, entry.name], *value = !byTime ? SGStatsPlays(entry.plays) : entry.ms ? SGStatsDuration(entry.ms) : SGStatsNoTime;
        SGModRow *row = SGPageRow(name, ^UIViewController *{ return SGListeningOnePage(kind, nil, entry.name, entry.detail); });
        NSMutableArray<NSString *> *spoken = [NSMutableArray array];
        if (entry.detail.length) [spoken addObject:entry.detail];
        if (!byTime) [spoken addObject:value];
        else if (entry.ms) [spoken addObject:SGStatsSpokenDuration(entry.ms)];
        NSString *move = moves ? SGPlacesMove(entry) : nil;
        if (move) [spoken addObject:move];
        row.cell = ^UITableViewCell *(UITableView *table) { return SGStatsLineCell(table, name, entry.detail, moves ? movedText(entry) : nil, value, spoken); };
        [rows addObject:row];
    }];
    return SGSection(kListNames[_list], rows);
}

@end

UIViewController *SGListeningPeriodPage(NSString *title, NSInteger days) {
    return [[SGPeriodPage alloc] initWithTitle:title days:days];
}
