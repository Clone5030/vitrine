// Imported lyrics, on the Lyrics page beside the sources: the .lrc and .ttml files kept (a swipe deletes one),
// Import for current track…, which links the file to the song playing, a local file or Spotify's, and Import
// lyrics…, matched by title and artist. Both open Files and copy the file in.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/PlayerState.h"
#import "LocalFiles.h"
#import "LocalLyrics.h"

typedef NS_ENUM(NSInteger, SGLRCImportRow) {
    SGLRCImportForTrack,
    SGLRCImportByName,
    SGLRCImportRowCount,
};

// A local file, or a song of Spotify's by its spotify:track: URI; nil for a podcast or nothing playing.
static NSString *playingTrack(void) {
    NSString *uri = SGURIString(SGPlayerState().track.URI);
    return SGLocalFileIs(uri) || [uri hasPrefix:@"spotify:track:"] ? uri : nil;
}

static NSString *titleOf(NSString *uri) {
    NSString *local = SGLocalFileInfo(uri)[@"title"];
    if ([local isKindOfClass:NSString.class] && local.length) return local;
    NSString *title = SGPlayerState().track.trackTitle;
    return [title isKindOfClass:NSString.class] && title.length ? title : nil;
}

@interface SGImportedLRCFilesPage : SGPage <UIDocumentPickerDelegate, SGPlayerStateObserver>
@end

@implementation SGImportedLRCFilesPage {
    NSArray<NSString *> *_files;
    UIView *_footer;
    // The song playing when Files opened for Import for current track, nil for Import lyrics…, and its title.
    NSString *_linkTo, *_linkTitle;
    NSString *_playing;   // the song Import for current track names
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Imported lyrics");
    return self;
}

static NSString *importInfo(void) {
    return SGL(@"Import for current track links an .lrc or .ttml file to the song playing, whatever its tags say, "
                      "and its lyrics come before every source's and Spotify's own. "
                      "Import lyrics… keeps a file for any track whose title and artist match its [ti:] and [ar:] tags, "
                      "a TTML file's musicName and artists, or its name as \"Artist - Title\"; a TTML file whose "
                      "spotifyId names a track is that track's. Swipe left on a file to delete it.");
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _footer = SGNote(@"Import for current track comes before every source. Swipe left on a file to delete it.");
    self.tableView.tableFooterView = _footer;
    SGAddPlayerStateObserver(self);
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSString *uri = playingTrack();
    if (uri == _playing || [uri isEqualToString:_playing] || !self.viewIfLoaded.window) return;
    _playing = uri;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _footer, 8, 24);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _files = SGImportedLRCFiles();
    _playing = playingTrack();
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return 2;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? MAX((NSInteger)_files.count, 1) : SGLRCImportRowCount;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return section == 0 ? SGSectionHeader(table, @"Files") : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return section == 0 ? SGSectionHeaderHeight() : SGSectionGap;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == 1) {
        UITableViewCell *cell = SGDequeueCell(table, @"import");
        if (path.row == SGLRCImportByName) {
            SGFillActionCell(cell, SGL(@"Import lyrics…"), SGL(@"Matched by title and artist"), NO);
            __weak typeof(self) weakSelf = self;
            cell.accessoryView = SGWithInfo(nil, ^{ if (weakSelf) SGShowNotice(weakSelf, SGL(@"Imported lyrics"), importInfo()); });
        } else {
            NSString *uri = playingTrack();
            NSString *title = titleOf(uri) ?: SGL(@"The song playing");
            SGFillCell(cell, SGL(@"Import for current track…"), uri ? title : SGL(@"Start playing a song first"),
                       uri ? SGAccentMark() : SGGrey(), nil);
        }
        BOOL enabled = path.row == SGLRCImportByName || playingTrack();
        cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        cell.accessibilityTraits = enabled ? UIAccessibilityTraitButton : UIAccessibilityTraitButton | UIAccessibilityTraitNotEnabled;
        return cell;
    }
    UITableViewCell *cell = SGDequeueCell(table, @"file");
    if (!_files.count) {
        SGFillCell(cell, SGL(@"No imported files"), nil, SGGrey(), nil);
        return cell;
    }
    SGFillCell(cell, _files[(NSUInteger)path.row], nil, nil, nil);
    return cell;
}

- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path {
    return path.section == 1 && (path.row == SGLRCImportByName || playingTrack());
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section != 1) return;
    _linkTo = path.row == SGLRCImportForTrack ? playingTrack() : nil;
    _linkTitle = _linkTo ? titleOf(_linkTo) : nil;
    if (path.row == SGLRCImportForTrack && !_linkTo) return;
    // Neither .lrc nor .ttml is a type the system registers on iOS 16, and a TTML may come typed as XML or as
    // nothing, so Files offers any file (every one conforms to data) and the name is checked after.
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section != 0 || !_files.count) return nil;
    NSString *name = _files[(NSUInteger)path.row];
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:SGL(@"Delete")
        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
            BOOL deleted = SGDeleteImportedLRC(name);
            if (deleted) [self reloadFiles];
            else SGShowNotice(self, SGL(@"Could not delete the file"), nil);
            done(deleted);
        }];
    delete.image = [UIImage systemImageNamed:@"trash"];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

- (void)reloadFiles {
    _files = SGImportedLRCFiles();
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationFade];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (![@[@"lrc", @"ttml"] containsObject:url.pathExtension.lowercaseString]) {
        SGShowNotice(self, SGL(@"Not a lyrics file"), SGL(@"Pick a file whose name ends in .lrc or .ttml."));
        return;
    }
    NSError *error = nil;
    NSString *name = SGImportLRC(url, _linkTo, &error);
    if (!name) {
        SGShowNotice(self, SGL(@"Could not import the file"), SGL(error.localizedDescription));
        return;
    }
    [self reloadFiles];
    if (_linkTo && [SGImportedLyricsLinkFor(_linkTo) isEqualToString:name]) {
        SGShowNotice(self, SGL(@"Lyrics linked"), _linkTitle ? [NSString stringWithFormat:SGL(@"%@ now gives the lyrics for \"%@\"."), name, _linkTitle]
                                                             : [NSString stringWithFormat:SGL(@"%@ now gives the lyrics for this song."), name]);
    }
}

@end

UIViewController *SGImportedLRCPage(void) {
    return [SGImportedLRCFilesPage new];
}
