#import "Core/SGCore.h"
#import "StatsPages.h"

NSString *const SGStatsNoTime = @"–";
NSString *const SGStatsLoading = @"Loading…";

NSLocale *SGStatsLocale(void) { return SGLanguageLocale(); }

static NSString *durationIn(int64_t ms, NSDateComponentsFormatterUnitsStyle style) {
    static NSDateComponentsFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateComponentsFormatter new];
        NSCalendar *calendar = SGTimesCalendar();
        calendar.locale = SGStatsLocale();
        formatter.calendar = calendar;
    }
    formatter.unitsStyle = style;
    formatter.allowedUnits = ms > 0 && ms < 60000 ? NSCalendarUnitSecond : NSCalendarUnitHour | NSCalendarUnitMinute;
    return [formatter stringFromTimeInterval:ms / 1000];
}

NSString *SGStatsDuration(int64_t ms) { return durationIn(ms, NSDateComponentsFormatterUnitsStyleAbbreviated); }
NSString *SGStatsSpokenDuration(int64_t ms) { return durationIn(ms, NSDateComponentsFormatterUnitsStyleFull); }

NSString *SGStatsNumber(NSUInteger number) {
    static NSNumberFormatter *formatter;
    if (!formatter) {
        formatter = [NSNumberFormatter new];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        formatter.locale = SGStatsLocale();
    }
    return [formatter stringFromNumber:@(number)];
}

NSString *SGStatsPlays(NSUInteger plays) {
    // With the locale, it groups the digits as SGStatsNumber does.
    return [[NSString alloc] initWithFormat:SGL(plays == 1 ? @"%lu play" : @"%lu plays") locale:SGStatsLocale(), (unsigned long)plays];
}

NSString *SGStatsDate(int64_t at, NSString *format) {
    static NSMutableDictionary<NSString *, NSDateFormatter *> *formatters;
    if (!formatters) formatters = [NSMutableDictionary dictionary];
    NSDateFormatter *formatter = formatters[format];
    if (!formatter) {
        formatter = formatters[format] = [NSDateFormatter new];
        formatter.locale = SGStatsLocale();
        formatter.calendar = SGTimesCalendar();
        [formatter setLocalizedDateFormatFromTemplate:format];
    }
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:at]];
}

// The language can write the hours another way than the phone does, which may be set by hand.
static BOOL halfDays(void) {
    return [[NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:NSLocale.currentLocale] containsString:@"a"];
}

NSString *SGStatsTime(int64_t at) { return SGStatsDate(at, halfDays() ? @"hmma" : @"Hmm"); }

NSString *SGStatsDay(int64_t at) {
    static NSDateFormatter *relative;
    if (!relative) {
        relative = [NSDateFormatter new];
        relative.locale = SGStatsLocale();
        relative.calendar = SGTimesCalendar();
        relative.dateStyle = NSDateFormatterMediumStyle;
        relative.doesRelativeDateFormatting = YES;
        relative.formattingContext = NSFormattingContextBeginningOfSentence;
    }
    NSCalendar *calendar = SGTimesCalendar();
    NSDate *day = [NSDate dateWithTimeIntervalSince1970:at];
    if ([calendar isDateInToday:day] || [calendar isDateInYesterday:day]) return [relative stringFromDate:day];
    BOOL thisYear = [calendar isDate:day equalToDate:NSDate.date toUnitGranularity:NSCalendarUnitYear];
    return SGStatsDate(at, thisYear ? @"EEEEdMMMM" : @"EEEEdMMMMy");
}

static NSString *hourAs(NSString *format, NSUInteger hour) {
    static NSMutableDictionary<NSString *, NSDateFormatter *> *formatters;
    if (!formatters) formatters = [NSMutableDictionary dictionary];
    NSDateFormatter *formatter = formatters[format];
    if (!formatter) {
        formatter = formatters[format] = [NSDateFormatter new];
        formatter.locale = SGStatsLocale();
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];   // the first day of 1970 has every hour there
        [formatter setLocalizedDateFormatFromTemplate:format];
    }
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:hour * 3600.0]];
}

NSString *SGStatsHour(NSUInteger hour) {
    NSString *format = halfDays() ? @"ha" : @"Hmm";
    return [NSString stringWithFormat:@"%@–%@", hourAs(format, hour), hourAs(format, (hour + 1) % 24)];
}

NSString *SGStatsShortHour(NSUInteger hour) { return hourAs(halfDays() ? @"ha" : @"H", hour); }

// Days and months only at the ends, where they say from when to when.
NSString *(^SGStatsPartAxis(SGStep step, NSArray<NSNumber *> *starts))(NSUInteger) {
    return ^NSString *(NSUInteger bar) {
        if (step != SGStepYear && bar && bar + 1 < starts.count) return nil;
        return SGStatsDate(starts[bar].longLongValue, step == SGStepDay ? @"dMMM" : step == SGStepMonth ? @"MMMy" : @"y");
    };
}

NSString *(^SGStatsPartName(SGStep step, NSArray<NSNumber *> *starts))(NSUInteger) {
    return ^NSString *(NSUInteger bar) {
        return SGStatsDate(starts[bar].longLongValue, step == SGStepDay ? @"EEEdMMMy" : step == SGStepMonth ? @"MMMMy" : @"y");
    };
}

UITableViewCell *SGStatsLineCell(UITableView *table, NSString *title, NSString *detail, NSAttributedString *before, NSString *value, NSArray<NSString *> *spoken) {
    UITableViewCell *cell = SGDequeueCell(table, @"stats line");
    SGFillCell(cell, title, detail, nil, nil);
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    if (before) [text appendAttributedString:before];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:value ?: @"" attributes:@{NSFontAttributeName: SGTitleFont(), NSForegroundColorAttributeName: SGGrey()}]];
    if (SGAccessibilityTextSize()) {
        // Under the title, as SGModPage puts a value at these sizes.
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        NSMutableAttributedString *under = [NSMutableAttributedString new];
        if (detail.length) [under appendAttributedString:[[NSAttributedString alloc] initWithString:[detail stringByAppendingString:@"\n"]
            attributes:@{NSFontAttributeName: SGSubtitleFont(), NSForegroundColorAttributeName: SGGrey()}]];
        [under appendAttributedString:text];
        content.secondaryAttributedText = under;
        cell.contentConfiguration = content;
        cell.accessoryView = SGChevronView();
    } else {
        UILabel *label = [UILabel new];
        label.attributedText = text;
        cell.accessoryView = SGLabelAndChevron(label);
    }
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityTraits = UIAccessibilityTraitButton;
    cell.accessibilityLabel = [[@[title] arrayByAddingObjectsFromArray:spoken] componentsJoinedByString:@", "];
    return cell;
}
