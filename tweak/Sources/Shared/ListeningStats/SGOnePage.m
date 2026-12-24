// The page of one song, artist or album: all there is of it on this phone, opened from a line of a top list and from Spotify's ⋯ menus (StatsMenu.x).
#import "Core/SGCore.h"
#import "ListeningStats.h"
#import "SGBarsChart.h"
#import "SGPlayLog.h"
#import "StatsPages.h"

enum { kTopTracks = 10, kAlbumTracks = 100 };

// Its name in full. SGStatRow would look it up in the app language.
static SGModRow *nameRow(NSString *name) {
    SGModRow *row = SGStatRow(nil, nil);
    row.cell = ^UITableViewCell *(UITableView *table) {
        UITableViewCell *cell = SGDequeueCell(table, @"stats name");
        SGFillCell(cell, name, nil, nil, nil);
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        content.textProperties.font = SGPageFont(17, YES);
        cell.contentConfiguration = content;
        return cell;
    };
    return row;
}

static NSArray<SGModSection *> *sectionsOf(SGStatKind kind, NSString *name, NSString *artist, SGOneStats *one, SGBarsChart *bars) {
    NSMutableArray<SGModRow *> *what = [NSMutableArray arrayWithObject:nameRow(name)];
    if (kind != SGStatArtist && artist.length) {
        SGModRow *by = SGPageRow(@"Artist", ^UIViewController *{ return SGListeningOnePage(SGStatArtist, nil, artist, nil); });
        by.cell = ^UITableViewCell *(UITableView *table) { return SGStatsLineCell(table, SGL(@"Artist"), nil, nil, artist, @[artist]); };
        [what addObject:by];
    }
    NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObject:SGSection(nil, what)];

    NSString *note = one.since ? [[NSString stringWithFormat:SGL(@"History on this phone starts on %@."), SGStatsDate(one.since, @"dMMMMy")] stringByReplacingOccurrencesOfString:@".." withString:@"."] : nil;
    if (one && !one.plays) {
        [sections addObject:SGNotedSection(nil, @[SGStatRow(@"No plays found", nil)], note)];
        return sections;
    }
    NSString *(^shown)(NSString *) = ^NSString *(NSString *value) { return one ? value : SGStatsLoading; };
    NSString *plays = shown(SGStatsNumber(one.plays)), *time = shown(one.ms ? SGStatsDuration(one.ms) : SGStatsNoTime), *first = shown(SGStatsDate(one.first, @"dMMMy")), *last = shown(SGStatsDate(one.last, @"dMMMy"));
    [sections addObject:SGNotedSection(@"All time", @[
        SGStatRow(@"Plays", ^NSString *{ return plays; }),
        SGStatRow(@"Listening time", ^NSString *{ return time; }),
        SGStatRow(@"First played", ^NSString *{ return first; }),
        SGStatRow(@"Last played", ^NSString *{ return last; }),
    ], note)];
    if (!one) return sections;

    if (one.parts.count > 1) {
        SGModRow *drawn = SGStatRow(nil, nil);
        drawn.cell = ^UITableViewCell *(UITableView *table) {
            NSString *(^written)(int64_t) = ^NSString *(int64_t count) { return SGStatsPlays((NSUInteger)count); };
            [bars showBars:one.parts label:SGL(@"Plays over time") axis:SGStatsPartAxis(one.step, one.starts) name:SGStatsPartName(one.step, one.starts) written:written spoken:written];
            return bars;
        };
        [sections addObject:SGNotedSection(@"Plays over time", @[drawn], @"Drag across the chart to read each bar.")];
    }
    NSMutableArray<SGModRow *> *tracks = [NSMutableArray array];
    [one.tracks enumerateObjectsUsingBlock:^(SGStatEntry *entry, NSUInteger i, BOOL *stop) {
        NSString *title = [NSString stringWithFormat:@"%lu. %@", (unsigned long)i + 1, entry.name], *count = SGStatsPlays(entry.plays);
        SGModRow *row = SGPageRow(title, ^UIViewController *{ return SGListeningOnePage(SGStatTrack, nil, entry.name, entry.detail); });
        row.cell = ^UITableViewCell *(UITableView *table) { return SGStatsLineCell(table, title, nil, nil, count, @[count]); };
        [tracks addObject:row];
    }];
    if (tracks.count) [sections addObject:SGSection(kind == SGStatArtist ? @"Top tracks" : @"Tracks you played", tracks)];
    return sections;
}

UIViewController *SGListeningOnePage(SGStatKind kind, NSString *uri, NSString *name, NSString *artist) {
    SGBarsChart *bars = [SGBarsChart new];
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Your plays" intro:nil sections:sectionsOf(kind, name, artist, nil, bars) footer:nil];
    int64_t now = (int64_t)time(NULL);
    __weak SGModPage *weakPage = page;
    [SGListeningLog() withPlays:^(NSArray<SGPlay *> *plays) {
        SGOneStats *one = SGStatsOfOne(plays, kind, uri, name, artist, now, SGTimesCalendar(), kind == SGStatArtist ? kTopTracks : kAlbumTracks);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakPage replaceSettingsSections:sectionsOf(kind, one.name, one.artist, one, bars)]; });
    }];
    return page;
}
