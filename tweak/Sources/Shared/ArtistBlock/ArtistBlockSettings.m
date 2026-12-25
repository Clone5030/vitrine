// The Blocked artists & songs page: the artists' switch, whether a featured credit counts, blocking someone off the
// track playing now, and the list, swiped to unblock; then the song playing and the blocked songs, which are
// skipped with the switch off too. The hook reads all of it per track, so a change needs no restart.
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "ArtistBlock.h"

typedef NS_ENUM(NSInteger, SGArtistSection) {
    SGArtistSectionSwitch,
    SGArtistSectionAdd,
    SGArtistSectionList,
    SGArtistSectionAddSong,
    SGArtistSectionSongs,
    SGArtistSectionCount,
};

@interface SGArtistBlockPage : SGPage
@end

static NSString *songsNote(void) {
    return SGL(@"These songs are always skipped, and so is the same recording on another album. A live version or a remix is another recording and still plays.");
}

@implementation SGArtistBlockPage {
    NSArray<NSDictionary *> *_blocked, *_songs;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Blocked artists & songs");
    _blocked = SGBlockedArtists();
    _songs = SGBlockedSongs();
    return self;
}

// A song's menu blocks and unblocks too, over this page or with the player open.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)reload {
    _blocked = SGBlockedArtists();
    _songs = SGBlockedSongs();
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return SGArtistSectionCount;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGArtistSectionSwitch) return 2;
    if (section == SGArtistSectionList) return MAX((NSInteger)_blocked.count, 1);
    if (section == SGArtistSectionSongs) return MAX((NSInteger)_songs.count, 1);
    return 1;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    if (section == SGArtistSectionList) return SGSectionHeader(table, @"Blocked artists");
    if (section == SGArtistSectionSongs) return SGSectionHeader(table, @"Blocked songs");
    return nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return section == SGArtistSectionList || section == SGArtistSectionSongs ? SGSectionHeaderHeight() : SGSectionGap;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return section == SGArtistSectionSongs ? SGSectionFooterHeight(table, songsNote()) : CGFLOAT_MIN;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    return section == SGArtistSectionSongs ? SGSectionFooter(table, songsNote()) : nil;
}

// Which credit counts, a menu that waits on the switch over it.
- (UITableViewCell *)modeCell:(UITableView *)table {
    UITableViewCell *cell = SGDequeueCell(table, @"artistMode");
    SGFillCell(cell, SGL(@"Skip when the artist is"), nil, nil, nil);
    BOOL on = SGFlag(SGKeyArtistBlock, NO), featured = SGFlag(SGKeyArtistBlockFeatured, NO);
    __weak typeof(self) weakSelf = self;
    UIAction *(^item)(NSString *, NSString *, BOOL) = ^UIAction *(NSString *title, NSString *note, BOOL value) {
        UIAction *action = [UIAction actionWithTitle:SGL(title) image:nil identifier:nil handler:^(UIAction *picked) {
            SGSetEnabled(SGKeyArtistBlockFeatured, value);
            [weakSelf reload];
        }];
        action.subtitle = SGL(note);
        action.state = featured == value ? UIMenuElementStateOn : UIMenuElementStateOff;
        return action;
    };
    NSString *value = SGL(featured ? @"Main or featured" : @"The main artist");
    UIButton *menu = SGMenuButton(SGL(@"Skip when the artist is"), value, NO, @[
        item(@"The main artist", @"The first name on the track", NO), item(@"Main or featured", @"Any credit on the track", YES)]);
    menu.userInteractionEnabled = on;
    if (!on) menu.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
    SGEndWithMenu(cell, menu, value);
    cell.contentView.alpha = on ? 1 : SGWaitingAlpha;
    SGSetEndAlpha(cell, cell.contentView.alpha);
    cell.accessibilityHint = on ? nil : [NSString stringWithFormat:SGL(@"Turn on %@ first."), SGL(@"Skip blocked artists")];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGArtistSectionSwitch && path.row == 1) return [self modeCell:table];
    UITableViewCell *cell = SGDequeueCell(table, path.section == SGArtistSectionAdd || path.section == SGArtistSectionAddSong ? @"artistAction" : @"artist");
    switch (path.section) {
        case SGArtistSectionSwitch: {
            SGFillCell(cell, SGL(@"Skip blocked artists"), nil, nil, nil);
            UISwitch *toggle = [UISwitch new];
            toggle.onTintColor = SGAccentFill();
            toggle.on = SGFlag(SGKeyArtistBlock, NO);
            [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case SGArtistSectionAdd:
            SGFillActionCell(cell, SGL(@"Block from what's playing…"), nil, NO);
            break;
        case SGArtistSectionAddSong:
            SGFillActionCell(cell, SGL(@"Block the song playing"), nil, NO);
            break;
        case SGArtistSectionSongs: {
            NSDictionary *song = _songs.count ? _songs[(NSUInteger)path.row] : nil;
            if (song) SGFillCell(cell, song[SGArtistName], song[SGSongArtist], nil, nil);
            else SGFillCell(cell, SGL(@"No songs yet"), nil, SGGrey(), nil);
            break;
        }
        default:
            if (!_blocked.count) {
                SGFillCell(cell, SGL(@"No one yet"), nil, SGGrey(), nil);
                break;
            }
            NSDictionary *artist = _blocked[(NSUInteger)path.row];
            SGFillCell(cell, artist[SGArtistName], nil, nil, nil);
            break;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    return (path.section == SGArtistSectionList && _blocked.count) || (path.section == SGArtistSectionSongs && _songs.count);
}

- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)path {
    return SGL(@"Unblock");
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete) return;
    if (path.section == SGArtistSectionSongs) SGUnblockSong(_songs[(NSUInteger)path.row][SGArtistURI]);
    else SGUnblockArtist(_blocked[(NSUInteger)path.row][SGArtistURI]);
    [self reload];
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == SGArtistSectionAdd) {
        [self pickFromPlaying:[table cellForRowAtIndexPath:path]];
    } else if (path.section == SGArtistSectionAddSong) {
        NSDictionary *song = SGPlayingSong();
        if (!song) {
            [self nothingPlaying:SGL(@"Play the song first, then come back here.")];
            return;
        }
        SGBlockSong(song[SGArtistURI], song[SGArtistName], song[SGSongArtist]);
        [self reload];
    }
}

- (void)nothingPlaying:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Nothing playing") message:message
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)pickFromPlaying:(UIView *)source {
    NSArray<NSDictionary *> *artists = SGPlayingArtists();
    if (!artists.count) {
        [self nothingPlaying:SGL(@"Play a track by the artist first, then come back here.")];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(@"Block")
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [artists enumerateObjectsUsingBlock:^(NSDictionary *artist, NSUInteger index, BOOL *stop) {
        BOOL blocked = SGArtistBlocked(artist[SGArtistURI]);
        NSString *title = index == 0 ? artist[SGArtistName] : [NSString stringWithFormat:SGL(@"%@ (featured)"), artist[SGArtistName]];
        UIAlertAction *action = [UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            SGBlockArtist(artist);
            [self reload];
        }];
        action.enabled = !blocked;
        [sheet addAction:action];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    SGPresentDark(sheet);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)toggled:(UISwitch *)toggle {
    SGSetEnabled(SGKeyArtistBlock, toggle.on);
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:SGArtistSectionSwitch]] withRowAnimation:UITableViewRowAnimationFade];
}

@end

UIViewController *SGArtistBlockSettingsPage(void) {
    return [SGArtistBlockPage new];
}
