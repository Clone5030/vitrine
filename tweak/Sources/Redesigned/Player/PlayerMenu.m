// Player redesign: the ⋯ opens the system menu (Redesigned/ContextMenu): Share, Add to playlist and Add to
// queue in a row at its top, then the player's own items here, then More with the rest of Spotify's rows. The
// player's items take over what Speed and pitch's block is on Spotify's sheet:
//
//     Speed, Pitch & Reverb   opens the sliders in a popover from the ⋯ (SGPlayerShowSpeedPitchPanel): speed,
//                             pitch, reverb and Pitch follows speed, as on Spotify's sheet (issue #14)
//     Sleep Timer             the mod's sleep timer submenu (5m–1h, End of Chapter on episodes with chapters,
//                             End of Episode/Track, End of Show/Album or Playlist)
//     Lyrics Source           a song's lyrics from another source than the one the order chose (issue #67), in a
//                             popover from the ⋯ that asks every source and lists each as it answers
//     Lyrics timing           this song's lyrics earlier or later than the Lyrics page's Delay has them, in steps
//                             of 0.1 and 0.5 s that leave the menu open, shown only for a song with timed lyrics
//     Lyrics in Picture in Picture   the song's lyrics in the system's small window over other apps
//                             (Shared/LyricsPiP), shown only for a song with timed lyrics
//     Download                Pixie's download of the song playing (Shared/Pixie), only while Pixie is loaded
//
// The item says under its name what is not as Spotify plays it, so the menu reads as a settings summary.
#import <math.h>
#import "Core/SGCore.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/ContextMenu/SGRDropdownController.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsPiP/LyricsPiP.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Pixie/PixieDownloads.h"
#import "Shared/SponsorBlock/SGSponsorBlockEditor.h"
#import "Settings/SGPageStyle.h"
#import "Player.h"
#import "Redesigned/Theme/PlayerSkin.h"

static UIImage *symbol(NSString *name) {
    return [UIImage systemImageNamed:name];
}

static NSString *speedText(double speed) {
    NSString *text = [NSString stringWithFormat:@"%.2f", speed];
    while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return [text stringByAppendingString:@"×"];
}

static NSString *semitonesText(float semitones) {
    if (semitones == 0) return @"Original";
    return [NSString stringWithFormat:@"%@%.0f %@", semitones > 0 ? @"+" : @"−", fabsf(semitones), fabsf(semitones) == 1 ? @"Semitone" : @"Semitones"];
}

// While pitch follows a speed that is not normal, the speed sets the pitch and the semitones are not played
// (SGTimePitch.h), so they stand aside, as on the sheet.
static BOOL pitchFollowing(void) {
    return SGPlayerSpeedAllowed() && SGPlayerPitchFollowsSpeed() && SGPlayerSpeed() != 1;
}

// One item for the three, which says what is not as Spotify plays it, or Normal.
static UIAction *soundMenu(UIView *anchor) {
    __weak UIView *from = anchor;
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    if (SGPlayerSpeedAllowed() && fabs(SGPlayerSpeed() - 1) >= 0.01) [changed addObject:speedText(SGPlayerSpeed())];
    if (SGPlayerPitchAvailable() && !pitchFollowing() && SGPlayerPitch() != 0) [changed addObject:semitonesText(SGPlayerPitch())];
    if (SGPlayerReverb() > 0) [changed addObject:[NSString stringWithFormat:@"Reverb %.0f%%", SGPlayerReverb()]];
    UIAction *open = [UIAction actionWithTitle:@"Speed, Pitch & Reverb" image:symbol(@"slider.horizontal.3") identifier:SGRDropdownSpeedAction
                                       handler:^(UIAction *action) {
        if (SGBelowiOS26()) {
            UIViewController *panel = SGPlayerSpeedPitchPanelController();
            if (SGRDropdownPresentContent(from, panel, panel.preferredContentSize)) return;
        }
        SGPlayerShowSpeedPitchPanel(from);
    }];
    open.subtitle = changed.count ? [changed componentsJoinedByString:@", "] : @"Normal";
    return open;
}

static NSString *sheetKind(void);

static NSString *timingText(NSArray<SGKaraokeLine *> *lines) {
    switch (SGKaraokeLinesTiming(lines)) {
        case SGKaraokeTimingWords: return @"Word by word";
        case SGKaraokeTimingLine: return @"Line by line";
        default: return @"Not synced";
    }
}

// A row of the panel: a source to pick (nil key: Automatic), or one still asked, or the note that none has lines,
// and last the row that fetches the track's lyrics again.
@interface SGRSourceRow : NSObject
@property (nonatomic, copy) NSString *key, *title, *subtitle;
@property (nonatomic) BOOL picked, asking, note, again;
@end

@implementation SGRSourceRow
@end

static NSArray<SGRSourceRow *> *sourceRows(NSString *track) {
    NSArray<NSString *> *asking = nil;
    NSDictionary<NSString *, SGLyricsResult *> *offers = SGLyricsOffersSoFar(track, &asking);
    NSString *current = SGLyricsChosenSource(track);
    SGRSourceRow *automatic = [SGRSourceRow new];
    automatic.title = @"Automatic";
    automatic.subtitle = current ? @"As the order chooses" : SGLyricsCreditFor(track);
    automatic.picked = !current;
    NSMutableArray<SGRSourceRow *> *rows = [NSMutableArray arrayWithObject:automatic];
    for (NSString *key in SGLyricsOrder()) {
        SGLyricsResult *offer = offers[key];
        BOOL out = [asking containsObject:key];
        if (!offer && !out) continue;
        SGRSourceRow *row = [SGRSourceRow new];
        row.key = key;
        row.title = SGLyricsProviderFor(key).name;
        row.subtitle = offer ? timingText(offer.karaokeLines) : @"Asking…";
        row.asking = !offer;
        row.picked = offer && [key isEqualToString:current];
        [rows addObject:row];
    }
    if (rows.count == 1) {
        SGRSourceRow *none = [SGRSourceRow new];
        none.title = @"No Source Has Lyrics";
        none.note = YES;
        [rows addObject:none];
    }
    SGRSourceRow *again = [SGRSourceRow new];
    again.title = @"Fetch Lyrics Again";
    again.subtitle = @"Forgets the saved lyrics and asks every source";
    again.again = YES;
    [rows addObject:again];
    return rows;
}

static void chooseRow(NSString *track, SGRSourceRow *row) {
    if (row.again) SGLyricsFetchAgain(track);
    else if (row.key) SGLyricsChooseSource(track, row.key);
    else SGLyricsChooseAutomatic(track);
}

// The live dropdown's data belongs to the current track, not to the
// UIAction that happened to open it. PlayerState publishes on main.
static NSNotificationName const kLiveLyricsRowsChanged = @"Vitrine.LiveLyricsRowsChanged";
@interface SGRLiveLyricsWatcher : NSObject <SGPlayerStateObserver>
@property (nonatomic, copy) NSString *track;
@end
@implementation SGRLiveLyricsWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSString *track = SGKaraokePlayingTrack();
    if (track == self.track || [track isEqualToString:self.track]) return;
    self.track = track;
    [NSNotificationCenter.defaultCenter postNotificationName:kLiveLyricsRowsChanged object:nil];
}
@end
static void watchLiveLyrics(void) {
    static SGRLiveLyricsWatcher *watcher;
    static id offers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        watcher = [SGRLiveLyricsWatcher new];
        watcher.track = SGKaraokePlayingTrack();
        SGAddPlayerStateObserver(watcher);
        // posted on main: Shared/LyricsSources/LyricsPick.m posts it from a dispatch_async to the main queue.
        offers = [NSNotificationCenter.defaultCenter addObserverForName:SGLyricsOffersDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if ([note.object isEqual:SGKaraokePlayingTrack()])
                [NSNotificationCenter.defaultCenter postNotificationName:kLiveLyricsRowsChanged object:nil];
        }];
        (void)offers;
    });
}
static UIMenu *ownedLyricsSourceRows(NSString *track) {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    if (!track.length) {
        UIAction *unavailable = [UIAction actionWithTitle:@"No song playing" image:nil identifier:nil handler:^(__unused UIAction *selected) {}];
        unavailable.attributes = UIMenuElementAttributesDisabled;
        return [UIMenu menuWithTitle:@"Lyrics Source" children:@[unavailable]];
    }
    for (SGRSourceRow *row in sourceRows(track)) {
        UIAction *action = [UIAction actionWithTitle:row.title image:nil identifier:nil handler:^(__unused UIAction *selected) {
            if ([track isEqualToString:SGKaraokePlayingTrack()]) chooseRow(track, row);
        }];
        action.subtitle = row.subtitle;
        action.attributes = (row.asking || row.note) ? UIMenuElementAttributesDisabled : 0;
        action.state = row.picked ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    return [UIMenu menuWithTitle:@"Lyrics Source" children:actions];
}

// The Lyrics Source panel, a popover from the ⋯ like Speed, Pitch & Reverb's: a menu's submenu ran its rows
// under its own title when scrolled, and could not take a source that answered after it opened. Here the title
// scrolls with the rows, and each answer fills its row in while the panel is open.
@interface SGRLyricsSourcePanel : UITableViewController
@property (nonatomic, copy) NSString *track;
@end

@implementation SGRLyricsSourcePanel {
    NSArray<SGRSourceRow *> *_rows;
}

static const CGFloat kSourcePanelWidth = 300, kSourcePanelMaxHeight = 440;

- (instancetype)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = UIColor.clearColor;
    UILabel *title = [UILabel new];
    title.text = @"Lyrics Source";
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    title.textColor = UIColor.labelColor;
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    title.frame = CGRectMake(20, 16, kSourcePanelWidth - 40, ceil(title.font.lineHeight));
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kSourcePanelWidth, CGRectGetMaxY(title.frame) + 6)];
    [header addSubview:title];
    self.tableView.tableHeaderView = header;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(offersChanged:) name:SGLyricsOffersDidChangeNotification object:nil];
    if (_track.length) SGLyricsAskOffers(_track);
    [self rebuild];
}

// Below iOS 26 the popover's blur gives way to the ⋯ menu's glass, as Speed, Pitch & Reverb's does (PlayerPanelGlass.m).
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGPlayerStylePanel(self.view);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGPlayerStylePanel(self.view);
}

- (void)offersChanged:(NSNotification *)note {
    if ([note.object isEqual:_track]) [self rebuild];
}

// Automatic, checked while nothing is picked and naming what the order chose, then the sources in the order:
// those with lines for the track, the one picked checked, and those still asked with a spinner.
- (void)rebuild {
    if (_track.length) {
        _rows = sourceRows(_track);
    } else {
        SGRSourceRow *unavailable = [SGRSourceRow new];
        unavailable.title = @"No song playing";
        unavailable.note = YES;
        _rows = @[unavailable];
    }
    [self.tableView reloadData];
    [self.tableView layoutIfNeeded];
    // Every responding provider can add or remove a row. The hosted Legacy
    // dropdown follows this intrinsic table height, rather than fixing it to
    // the first response or truncating it at an arbitrary 440pt. iOS 26's popover keeps its 440pt limit.
    CGFloat height = MAX(1, self.tableView.contentSize.height);
    if (!SGBelowiOS26()) height = MIN(height, kSourcePanelMaxHeight);
    self.preferredContentSize = CGSizeMake(kSourcePanelWidth, height);
    if (SGBelowiOS26()) SGRDropdownRefreshContentSize(self);
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return _rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SGRSourceRow *row = _rows[path.row];
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"source"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"source"];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = row.title;
    content.secondaryText = row.subtitle;
    BOOL dim = row.asking || row.note;
    content.textProperties.color = dim ? UIColor.secondaryLabelColor : UIColor.labelColor;
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    cell.tintColor = UIColor.labelColor;
    cell.selectionStyle = dim ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    cell.accessoryType = row.picked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    UIActivityIndicatorView *spinner = nil;
    if (row.asking) {
        spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
    }
    cell.accessoryView = spinner;
    cell.accessibilityTraits = dim ? UIAccessibilityTraitNotEnabled : UIAccessibilityTraitButton | (row.picked ? UIAccessibilityTraitSelected : 0);
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)path {
    SGRSourceRow *row = _rows[path.row];
    return row.asking || row.note ? nil : path;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    if ([_track isEqualToString:SGKaraokePlayingTrack()]) chooseRow(_track, _rows[path.row]);
    if (self.presentingViewController) [self dismissViewControllerAnimated:YES completion:nil];
    else SGRDropdownDismissHosted(self);
}
@end

// `anchor` is the button the menu opened from (the ⋯, or the lyrics button held), which the panel comes from.
static UIAction *lyricsSourceItem(UIView *anchor) {
    NSString *track = SGKaraokePlayingTrack();
    if (!SGLyricsEnabled() || !track.length || [sheetKind() isEqualToString:@"episode"]) return nil;
    __weak UIView *from = anchor;
    UIAction *open = [UIAction actionWithTitle:@"Lyrics Source" image:symbol(@"quote.bubble") identifier:SGRDropdownLyricsAction handler:^(UIAction *action) {
        if (SGBelowiOS26() && SGUseLegacyGlass()) {
            watchLiveLyrics();
            __block NSString *asked = nil;
            if (SGRDropdownPresentLiveRows(from, ^UIMenu *{
                NSString *current = SGKaraokePlayingTrack();
                if (current != asked && ![current isEqualToString:asked]) {
                    asked = current;
                    if (current.length) SGLyricsAskOffers(current);
                }
                return ownedLyricsSourceRows(current);
            }, kLiveLyricsRowsChanged, nil)) return;
        }
        SGRLyricsSourcePanel *panel = [SGRLyricsSourcePanel new];
        panel.track = SGKaraokePlayingTrack();
        panel.preferredContentSize = CGSizeMake(kSourcePanelWidth, 200);
        if (SGBelowiOS26() && SGRDropdownPresentAdaptiveContent(from, panel, panel.preferredContentSize)) return;
        SGPresentPopover(panel, from);
    }];
    open.subtitle = SGLyricsCreditFor(track);
    return open;
}

static NSString *offsetText(NSInteger ms) {
    return ms ? [NSString stringWithFormat:@"%+.1f s", ms / 1000.0] : @"No offset";
}

static UIMenuIdentifier const kTimingMenu = @"spotifyglass.lyricsTiming";

// `more` is the ⋯ the menu opened from, or `hold` the lyrics button's hold.
static UIMenu *lyricsTimingItem(UIView *more, UIContextMenuInteraction *hold) {
    NSString *track = SGKaraokePlayingTrack();
    if (!SGLyricsEnabled() || !track.length || [sheetKind() isEqualToString:@"episode"]) return nil;
    if (SGKaraokeLinesTiming(SGKaraokeLinesForTrack(track)) == SGKaraokeTimingNone) return nil;
    BOOL held = hold != nil;
    __weak UIContextMenuInteraction *weakHold = hold;
    __weak UIView *weakMore = more;
    // The menu is the song's it opened on: a change after the song has changed moves nothing. The menu stays up
    // after one, so what it says of the offset is put right in the menu it opened from.
    void (^change)(NSInteger) = ^(NSInteger ms) {
        if (![track isEqualToString:SGKaraokePlayingTrack()]) return;
        SGLyricsSetTrackOffsetMs(track, ms);
        UIContextMenuInteraction *shown = held ? weakHold : SGRSystemMenuFront(weakMore).contextMenuInteraction;
        [shown updateVisibleMenuWithBlock:^UIMenu *(UIMenu *visible) {
            return [visible.identifier isEqualToString:kTimingMenu] ? lyricsTimingItem(weakMore, weakHold) ?: visible : visible;
        }];
    };
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (NSNumber *step in @[@-100, @100, @-500, @500]) {
        NSInteger ms = step.integerValue;
        NSString *title = [NSString stringWithFormat:@"%@ %.1f s", ms < 0 ? @"Earlier" : @"Later", labs(ms) / 1000.0];
        UIAction *action = [UIAction actionWithTitle:title image:symbol(ms < 0 ? @"backward" : @"forward") identifier:nil
                                             handler:^(__unused UIAction *selected) { change(SGLyricsTrackOffsetMs(track) + ms); }];
        action.attributes = UIMenuElementAttributesKeepsMenuPresented;
        [actions addObject:action];
    }
    UIAction *reset = [UIAction actionWithTitle:@"Reset" image:symbol(@"arrow.counterclockwise") identifier:nil
                                        handler:^(__unused UIAction *selected) { change(0); }];
    reset.attributes = UIMenuElementAttributesKeepsMenuPresented | (SGLyricsTrackOffsetMs(track) ? 0 : UIMenuElementAttributesDisabled);
    [actions addObject:reset];
    UIMenu *menu = [UIMenu menuWithTitle:@"Lyrics timing" image:symbol(@"timer") identifier:kTimingMenu options:0 children:actions];
    menu.subtitle = offsetText(SGLyricsTrackOffsetMs(track));
    return menu;
}

// Pixie's download of the song playing, when Pixie is in the IPA. Its result comes up in Pixie's banner.
// It fills in once Pixie has looked up the song: a song already downloaded or downloading says so and is dimmed.
static UIMenuElement *downloadItem(void) {
    SPTPlayerTrack *track = SGPlayerState().track;
    NSString *uri = SGURIString(track.URI), *title = track.trackTitle;
    if (!SGPixieCanDownloadTrack(uri)) return nil;
    return [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SGPixieReadTrackState(uri, 1, ^(SGPixieTrackState state) {
            if (state == SGPixieTrackDownloaded || state == SGPixieTrackDownloading) {
                BOOL done = state == SGPixieTrackDownloaded;
                UIAction *shown = [UIAction actionWithTitle:done ? SGL(@"Downloaded") : SGL(@"Downloading…")
                                                      image:symbol(done ? @"arrow.down.circle.fill" : @"arrow.down.circle.dotted")
                                                 identifier:nil handler:^(__unused UIAction *action) {}];
                shown.attributes = UIMenuElementAttributesDisabled;
                completion(@[shown]);
                return;
            }
            completion(@[[UIAction actionWithTitle:SGL(@"Download") image:symbol(@"arrow.down.circle") identifier:nil
                                           handler:^(__unused UIAction *action) { SGPixieDownloadTrack(uri, title); }]]);
        });
    }];
}

static UIMenu *playerBackgroundMenu(void) {
    SGRPlayerBackgroundKind current = SGRPlayerBackground();
    BOOL hasPhoto = SGRPlayerHasPhoto();
    NSString *currentTitle = SGL(@"Fluid");
    NSArray<NSString *> *names = SGRPlayerBackgroundNames();
    if ((NSUInteger)current < names.count) {
        currentTitle = SGL(names[(NSUInteger)current]);
    }

    // Ordered exactly as in Settings (SGRPlayerBackgroundNames / SGRPlayerBackgroundKind)
    NSArray<NSArray *> *backgrounds = @[
        @[@(SGRPlayerBackgroundStill), SGL(@"Still"), @"photo.artframe"],
        @[@(SGRPlayerBackgroundColours), SGL(@"Colors"), @"paintpalette"],
        @[@(SGRPlayerBackgroundFluid), SGL(@"Fluid"), @"drop"],
        @[@(SGRPlayerBackgroundAnimated), SGL(@"Animated"), @"play.rectangle.on.rectangle"],
        @[@(SGRPlayerBackgroundVisualiser), SGL(@"Visualizer"), @"waveform"],
        @[@(SGRPlayerBackgroundBlack), SGL(@"Black"), @"circle.lefthalf.filled"],
        @[@(SGRPlayerBackgroundPhoto), SGL(@"Photo"), @"photo"],
    ];

    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (NSArray *bg in backgrounds) {
        SGRPlayerBackgroundKind kind = (SGRPlayerBackgroundKind)[bg[0] integerValue];
        if (kind == SGRPlayerBackgroundPhoto && !hasPhoto && current != SGRPlayerBackgroundPhoto) {
            continue;
        }
        NSString *title = bg[1];
        NSString *symbolName = bg[2];
        UIAction *act = [UIAction actionWithTitle:title image:symbol(symbolName) identifier:nil
                                          handler:^(__unused UIAction *action) {
            SGRPlayerMenuSetBackground(kind);
        }];
        if (kind == current) act.state = UIMenuElementStateOn;
        [actions addObject:act];
    }

    UIAction *pickPhoto = [UIAction actionWithTitle:hasPhoto ? SGL(@"Change Photo…") : SGL(@"Choose Photo…")
                                              image:symbol(@"photo.on.rectangle") identifier:nil
                                            handler:^(__unused UIAction *action) {
        SGRPlayerPickPhoto(^{
            SGRPlayerMenuSetBackground(SGRPlayerBackgroundPhoto);
        });
    }];

    NSArray<UIMenuElement *> *sections = @[
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:actions],
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[pickPhoto]],
    ];
    UIMenu *menu = [UIMenu menuWithTitle:SGL(@"Player Background") image:symbol(@"photo.on.rectangle.angled")
                              identifier:@"com.vitrine.player.background" options:0 children:sections];
    menu.subtitle = currentTitle;
    return menu;
}


static SPTPlayerState *activePlayerState(void) {
    SPTPlayerState *reported = SGPlayerState();
    if (reported && SGURIString(reported.track.URI).length) return reported;
    id player = SGPlayer() ?: SGKaraokePlayer();
    SPTPlayerState *ps = [player respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)player state] : nil;
    return (ps && SGURIString(ps.track.URI).length) ? ps : (reported ?: ps);
}

static NSInteger positionMsForState(SPTPlayerState *state) {
    if (state) {
        double seconds = -1;
        if (state.isPaused && [state respondsToSelector:@selector(positionAsOfTimestamp)]) {
            seconds = state.positionAsOfTimestamp;
        } else if ([state respondsToSelector:@selector(position)]) {
            seconds = state.position;
        }
        if (isfinite(seconds) && seconds >= 0) return (NSInteger)(seconds * 1000.0);
    }
    return SGKaraokePositionMs();
}

static void clearSpotifyNativeSleepTimerIfAny(void) {
    id player = SGPlayer() ?: SGKaraokePlayer();
    SPTPlayerState *state = activePlayerState();
    SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    NSUInteger type = [native respondsToSelector:@selector(type)] ? native.type : 0;
    if (!type && [player respondsToSelector:@selector(state)]) {
        SPTPlayerState *ps = [(id<SPTPlayer>)player state];
        SPTSleepTimer *pn = [ps respondsToSelector:@selector(sleepTimer)] ? ps.sleepTimer : nil;
        type = [pn respondsToSelector:@selector(type)] ? pn.type : 0;
    }
    if (type != 0 && [player respondsToSelector:@selector(setSleepTimer:durationSeconds:options:loggingParams:)]) {
        SGSleepTimerNoteNativeCleared();
        @try {
            [(id<SGPlayerSleepTimerControl>)player setSleepTimer:0 durationSeconds:nil options:nil loggingParams:nil];
        } @catch (__unused NSException *e) {}
    }
}

static NSString *formatRemainingTimer(NSTimeInterval left) {
    if (left <= 0) return SGL(@"Ending…");
    if (left < 60) return [NSString stringWithFormat:SGL(@"%lds left"), (long)MAX(1, llround(left))];
    long mins = (long)ceil(left / 60.0);
    if (mins >= 60 && (mins % 60) == 0) {
        long hrs = mins / 60;
        return hrs == 1 ? SGL(@"1 hr left") : [NSString stringWithFormat:SGL(@"%ld hr left"), hrs];
    }
    return [NSString stringWithFormat:SGL(@"%ld min left"), mins];
}

static UIMenuIdentifier const kSleepTimerMenu = @"spotifyglass.sleepTimer";

static NSString *sleepTimerSummary(SGSleepTimerMode mode, SPTSleepTimer *native, NSUInteger nativeType,
                                   BOOL isEpisode, BOOL isPodcast, BOOL *activeOut) {
    if (mode == SGSleepTimerAtTime) {
        NSDate *end = SGSleepTimerEnd();
        NSTimeInterval left = end ? end.timeIntervalSinceNow : 0;
        if (left > 0) {
            if (activeOut) *activeOut = YES;
            return formatRemainingTimer(left);
        }
    } else if (mode == SGSleepTimerEndOfChapter) {
        if (activeOut) *activeOut = YES;
        return SGL(@"End of Chapter");
    } else if (mode == SGSleepTimerEndOfTrack) {
        if (activeOut) *activeOut = YES;
        return isEpisode ? SGL(@"End of Episode") : SGL(@"End of Track");
    } else if (mode == SGSleepTimerEndOfAlbum) {
        if (activeOut) *activeOut = YES;
        return isPodcast ? SGL(@"End of Show or Playlist") : SGL(@"End of Album or Playlist");
    }

    if (nativeType == 1 && [native respondsToSelector:@selector(timestamp)] && [native.timestamp isKindOfClass:NSDate.class]) {
        NSTimeInterval left = native.timestamp.timeIntervalSinceNow;
        if (left > 0) {
            if (activeOut) *activeOut = YES;
            return formatRemainingTimer(left);
        }
    } else if (nativeType == 2) {
        if (activeOut) *activeOut = YES;
        return isEpisode ? SGL(@"End of Episode") : SGL(@"End of Track");
    }

    if (activeOut) *activeOut = NO;
    return SGL(@"Off");
}

static UIAction *endOfChapterAction(void) {
    UIAction *action = [UIAction actionWithTitle:SGL(@"End of Chapter") image:symbol(@"bookmark") identifier:nil
                                         handler:^(__unused UIAction *picked) {
        clearSpotifyNativeSleepTimerIfAny();
        SGSetSleepTimer(SGSleepTimerEndOfChapter, 0);
    }];
    if (SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter) action.state = UIMenuElementStateOn;
    return action;
}

// How long the submenu waits for Spotify to say whether the episode has chapters.
static const NSTimeInterval kChaptersWait = 5;

// End of Chapter for an episode whose chapters were asked for as this menu opened: the menu's loading row until the
// answer, then the row, or none.
static UIMenuElement *awaitedEndOfChapter(NSString *episode) {
    return [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        __block id loaded;
        __block BOOL answered = NO;
        void (^answer)(void) = ^{
            if (answered) return;
            answered = YES;
            if (loaded) [NSNotificationCenter.defaultCenter removeObserver:loaded];
            loaded = nil;
            SPTPlayerState *state = activePlayerState();
            BOOL playing = [SGURIString(state.track.URI) isEqualToString:episode];
            completion(playing && SGPodcastChapterAt(state, positionMsForState(state)) ? @[endOfChapterAction()] : @[]);
        };
        if (SGPodcastChaptersForURI(episode) || SGPodcastChaptersFailedForURI(episode)) {
            answer();
            return;
        }
        // Posted on the main thread.
        loaded = [NSNotificationCenter.defaultCenter addObserverForName:SGPodcastChaptersDidLoadNotification object:nil queue:nil
                                                             usingBlock:^(NSNotification *note) {
            if ([note.object isEqual:episode]) answer();
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kChaptersWait * NSEC_PER_SEC)), dispatch_get_main_queue(), answer);
    }];
}

static UIMenu *sleepTimerMenu(void) {
    SGSleepTimerMode modMode = SGSleepTimerCurrentMode();
    SPTPlayerState *state = activePlayerState();
    SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    NSUInteger nativeType = [native respondsToSelector:@selector(type)] ? native.type : 0;
    NSString *trackURI = SGURIString(state.track.URI);
    BOOL isEpisode = [trackURI hasPrefix:@"spotify:episode:"];
    BOOL isPodcast = isEpisode || [SGURIString(state.contextURI) hasPrefix:@"spotify:show:"];
    BOOL active = NO;
    NSString *summary = sleepTimerSummary(modMode, native, nativeType, isEpisode, isPodcast, &active);

    NSMutableArray<UIMenuElement *> *groups = [NSMutableArray array];
    if (active) {
        UIAction *turnOff = [UIAction actionWithTitle:SGL(@"Turn Off Timer") image:symbol(@"xmark.circle") identifier:nil handler:^(__unused UIAction *action) {
            SGSetSleepTimer(SGSleepTimerOff, 0);
            clearSpotifyNativeSleepTimerIfAny();
        }];
        turnOff.attributes = UIMenuElementAttributesDestructive;
        turnOff.subtitle = summary;
        [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[turnOff]]];
    }

    NSArray<NSArray *> *presets = @[
        @[SGL(@"5 Minutes"), @300],
        @[SGL(@"10 Minutes"), @600],
        @[SGL(@"15 Minutes"), @900],
        @[SGL(@"30 Minutes"), @1800],
        @[SGL(@"45 Minutes"), @2700],
        @[SGL(@"1 Hour"), @3600],
    ];
    NSMutableArray<UIAction *> *timeActions = [NSMutableArray arrayWithCapacity:presets.count];
    for (NSArray *preset in presets) {
        NSString *label = preset[0];
        NSTimeInterval secs = [preset[1] doubleValue];
        UIAction *act = [UIAction actionWithTitle:label image:nil identifier:nil handler:^(__unused UIAction *action) {
            clearSpotifyNativeSleepTimerIfAny();
            SGSetSleepTimer(SGSleepTimerAtTime, secs);
        }];
        [timeActions addObject:act];
    }
    [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:timeActions]];

    NSMutableArray<UIMenuElement *> *endChildren = [NSMutableArray array];
    if (isEpisode) {
        if (!SGPodcastChaptersForURI(trackURI)) SGPodcastChaptersPrefetch(trackURI);
        if (SGPodcastChapterAt(state, positionMsForState(state)) || (modMode == SGSleepTimerEndOfChapter && !SGPodcastChaptersFailedForURI(trackURI))) {
            [endChildren addObject:endOfChapterAction()];
        } else if (!SGPodcastChaptersForURI(trackURI) && !SGPodcastChaptersFailedForURI(trackURI)) {
            [endChildren addObject:awaitedEndOfChapter(trackURI)];
        }
    }

    UIAction *endTrack = [UIAction actionWithTitle:isEpisode ? SGL(@"End of Episode") : SGL(@"End of Track")
                                             image:symbol(isEpisode ? @"waveform" : @"music.note")
                                        identifier:nil
                                           handler:^(__unused UIAction *action) {
        clearSpotifyNativeSleepTimerIfAny();
        SGSetSleepTimer(SGSleepTimerEndOfTrack, 0);
    }];
    if (modMode == SGSleepTimerEndOfTrack || (modMode == SGSleepTimerOff && nativeType == 2)) {
        endTrack.state = UIMenuElementStateOn;
    }
    [endChildren addObject:endTrack];

    UIAction *endContext = [UIAction actionWithTitle:(isPodcast ? SGL(@"End of Show or Playlist") : SGL(@"End of Album or Playlist"))
                                               image:symbol(@"music.note.list")
                                          identifier:nil
                                             handler:^(__unused UIAction *action) {
        clearSpotifyNativeSleepTimerIfAny();
        SGSetSleepTimer(SGSleepTimerEndOfAlbum, 0);
    }];
    if (modMode == SGSleepTimerEndOfAlbum) {
        endContext.state = UIMenuElementStateOn;
    }
    [endChildren addObject:endContext];
    [groups addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:endChildren]];

    UIMenu *menu = [UIMenu menuWithTitle:SGL(@"Sleep Timer") image:symbol(active ? @"moon.zzz.fill" : @"moon.zzz")
                              identifier:kSleepTimerMenu options:0 children:groups];
    menu.subtitle = summary;
    return menu;
}

static NSArray<UIMenuElement *> *playerItems(UIView *more) {
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray arrayWithObject:soundMenu(more)];
    [items addObject:sleepTimerMenu()];
    [items addObject:playerBackgroundMenu()];
    UIAction *lyrics = lyricsSourceItem(more);
    if (lyrics) [items addObject:lyrics];
    UIMenu *timing = lyricsTimingItem(more, nil);
    if (timing) [items addObject:timing];
    UIAction *pip = SGLyricsPiPAction();
    if (pip) [items addObject:pip];
    UIMenuElement *download = downloadItem();
    if (download) [items addObject:download];
    UIAction *device = SGRPlayerSkinDeviceItem();
    if (device) [items addObject:device];
    if (SGSponsorBlockContributeAvailable()) {
        [items addObject:[UIAction actionWithTitle:@"SponsorBlock" image:symbol(@"shield.lefthalf.filled") identifier:nil
                                           handler:^(__unused UIAction *action) { SGSponsorBlockShowContribute(); }]];
    }
    return items;
}

#pragma mark - a hold on the lyrics button

// The song's lyrics source and timing where the lyrics are turned on, without the trip through the ⋯. Nothing comes
// up for a song with neither (an episode, lyrics off).
@interface SGRLyricsHoldMenu : NSObject <UIContextMenuInteractionDelegate>
@end

@implementation SGRLyricsHoldMenu
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    UIAction *source = lyricsSourceItem(interaction.view);
    if (source) [items addObject:source];
    UIMenu *timing = lyricsTimingItem(nil, interaction);
    if (timing) [items addObject:timing];
    if (!items.count) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        return [UIMenu menuWithChildren:items];
    }];
}
@end

void SGRPlayerLyricsMenuWatch(UIView *button) {
    static char kHoldKey;
    if (objc_getAssociatedObject(button, &kHoldKey)) return;
    static SGRLyricsHoldMenu *menu;
    if (!menu) menu = [SGRLyricsHoldMenu new];
    UIContextMenuInteraction *hold = [[UIContextMenuInteraction alloc] initWithDelegate:menu];
    [button addInteraction:hold];
    objc_setAssociatedObject(button, &kHoldKey, hold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// What the player is playing, from its URI (spotify:track:…, spotify:episode:…, spotify:local:…): a podcast's
// sheet has other rows than a song's.
static NSString *sheetKind(void) {
    NSArray<NSString *> *parts = [SGURIString(activePlayerState().track.URI) componentsSeparatedByString:@":"];
    return parts.count > 2 ? parts[1] : @"";
}

// Whether the ⋯ laid out last is the AI DJ's, whose sheet the landscape player's ⋯ opens then.
static BOOL sg_djMenu;

static void watch(UIView *button, UIAction *(^extra)(void), SGRMenuKind kind) {
    __weak UIView *more = button;
    SGRSystemMenuWatch(button, ^NSArray<UIMenuElement *> *{
        NSArray<UIMenuElement *> *items = playerItems(more);
        return extra ? [@[extra()] arrayByAddingObjectsFromArray:items] : items;
    }, kind);
}

void SGRPlayerMenuWatch(UIView *button) {
    sg_djMenu = NO;
    watch(button, nil, ^NSString *{ return sheetKind(); });
}

// The AI DJ's sheet has rows of its own (feedback, language, voice), so it is kept apart from a song's.
void SGRDJPlayerMenuWatch(UIView *button) {
    sg_djMenu = YES;
    watch(button, nil, ^NSString *{ return @"dj"; });
}

void SGRPlayerLandscapeMenuWatch(UIView *button, void (^turnBack)(void)) {
    watch(button, ^UIAction *{
        return [UIAction actionWithTitle:SGL(@"Exit Full Screen") image:symbol(@"arrow.down.right.and.arrow.up.left") identifier:nil
                                 handler:^(__unused UIAction *action) { turnBack(); }];
    }, ^NSString *{ return sg_djMenu ? @"dj" : sheetKind(); });
}
