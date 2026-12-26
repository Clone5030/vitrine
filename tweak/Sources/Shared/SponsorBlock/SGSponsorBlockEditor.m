// See SGSponsorBlockEditor.h. Submit and vote as EeveeSpotify Reincarnated has them (GPL-3.0), drawn with the
// system's own sheet, table, menus and alerts, so it takes the system's glass under either look.
#import "SGSponsorBlockEditor.h"
#import "SGSponsorBlock.h"
#import "SGSponsorBlockAPI.h"
#import "SGSponsorBlockContribute.h"
#import "SGSponsorBlockOverlay.h"
#import "SGSponsorBlockSkipper.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/SGRowMenu.h"
#import "Shared/Player/PlayerState.h"

static const NSTimeInterval kPreviewLead = 3;

// Posted when a submission's or a vote's request has ended, however it ended: an open editor and confirmation page look again.
static NSString *const kRequestEnded = @"SGSponsorBlockRequestEnded";
static BOOL sg_submitting;   // one submission at a time, so a second page cannot send a draft that is on its way

static NSString *userAgent(void) {
    return [@"Vitrine/" stringByAppendingString:@(SG_VERSION)];
}

static NSString *timeText(double seconds) {
    if (seconds < 0) return @"–";
    long tenths = lround(seconds * 10), minutes = tenths / 600;
    double rest = (tenths % 600) / 10.0;
    return minutes < 60 ? [NSString stringWithFormat:@"%ld:%04.1f", minutes, rest]
                        : [NSString stringWithFormat:@"%ld:%02ld:%04.1f", minutes / 60, minutes % 60, rest];
}

static NSString *categoryName(NSString *category) {
    return SGL(SGSponsorBlockCategoryDisplayName(category));
}

static NSString *actionName(NSString *action) {
    if ([action isEqualToString:@"mute"]) return SGL(@"Mute");
    if ([action isEqualToString:@"full"]) return SGL(@"Whole episode");
    return SGL(@"Skip");
}

// What a segment on the server is: "Skip · 1:00.0 – 1:30.0", or "Whole episode".
static NSString *segmentText(SGSponsorBlockSegment *segment) {
    if ([segment.actionType isEqualToString:@"full"]) return actionName(segment.actionType);
    return [NSString stringWithFormat:@"%@ · %@ – %@", actionName(segment.actionType), timeText(segment.start), timeText(segment.end)];
}

static NSString *playingEpisode(void) {
    return SGSponsorBlockSkipper.sharedSkipper.currentEpisodeID;
}

static double playerPosition(void) {
    SPTPlayerState *state = SGPlayerState();
    double position = state.isPaused ? state.positionAsOfTimestamp : state.position;
    return isfinite(position) && position > 0 ? position : 0;
}

// After a menu's pick as well, which may still be closing.
static void present(UIViewController *controller) {
    SGPresentAfterMenu(controller);   // dark, as SGPresentDark does
}

// What went well, in a notice that goes by itself. By name, as the editor's harness links this file without it.
static void showDone(NSString *title) {
    Class notice = NSClassFromString(@"SGAlbumQueueNotice");
    [notice showIn:nil title:title detail:nil symbol:@"checkmark.circle"];
}

static void showResult(NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    present(alert);
}

BOOL SGSponsorBlockContributeAvailable(void) {
    return SGFlag(SGKeySponsorBlockEnabled, NO) && SGFlag(SGKeySponsorBlockContribute, NO) && playingEpisode().length;
}

#pragma mark - the id

// Runs `proceed` once this server has an id. When only another server has one, the user says which to use.
static void withUserID(NSString *server, void (^proceed)(void)) {
    NSString *other = SGSponsorBlockOtherUserIDServer(server);
    if (!other) {
        SGSponsorBlockMakeUserID(server);
        proceed();
        return;
    }
    NSString *message = [NSString stringWithFormat:SGL(@"Your private ID belongs to %@. The server is now %@. The ID controls everything you have submitted, so send it only to a server you trust."),
                         other, SGSponsorBlockServerName(server)];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Another Server") message:message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *fresh = [UIAlertAction actionWithTitle:SGL(@"Make a New ID") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        SGSponsorBlockMakeUserID(server);
        proceed();
    }];
    [alert addAction:fresh];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Use My Existing ID") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        SGSponsorBlockUseOtherUserID(server);
        proceed();
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    alert.preferredAction = fresh;
    present(alert);
}

#pragma mark - voting

// A server that is not the standard one is named wherever something is about to be sent to it.
static NSString *voteNote(NSString *server) {
    NSString *name = SGSponsorBlockServerName(server);
    return [name isEqualToString:@"sponsor.ajay.app"] ? SGL(@"Votes are public.")
        : [NSString stringWithFormat:@"%@\n%@: %@", SGL(@"Votes are public."), SGL(@"Server"), name];
}

static void sendVote(NSString *server, SGSponsorBlockSegment *segment, SGSponsorBlockVote type, NSString *category) {
    withUserID(server, ^{
        NSURLRequest *request = SGSponsorBlockVoteRequest(server, segment.uuid, type, category, userAgent());
        SGSponsorBlockSend(request, ^(NSString *problem, BOOL answered) {
            if (problem && answered) {
                showResult(SGL(@"Vote Refused"), problem);
                return;
            }
            // Counted, or perhaps counted: what the server has now is there to see.
            SGSponsorBlockReload();
            [NSNotificationCenter.defaultCenter postNotificationName:kRequestEnded object:nil];
            // The server also answers this to a vote it does not count, so no more is claimed.
            if (!problem) showDone(SGL(@"Vote sent"));
            else showResult(SGL(@"Vote Not Confirmed"), [NSString stringWithFormat:@"%@\n\n%@", SGL(@"It is not known whether the vote arrived."), problem]);
        });
    });
}

// The categories a segment can be said to be instead.
static NSArray<NSString *> *otherCategories(SGSponsorBlockSegment *segment) {
    NSMutableArray<NSString *> *others = [NSMutableArray array];
    for (NSString *category in SGSponsorBlockAllCategories()) {
        if (![category isEqualToString:segment.category] && [SGSponsorBlockActions(category) containsObject:segment.actionType]) [others addObject:category];
    }
    return others;
}

static NSString *voteTitle(NSString *server, SGSponsorBlockSegment *segment) {
    return [NSString stringWithFormat:@"%@, %@\n%@", categoryName(segment.category), segmentText(segment), voteNote(server)];
}

static UIAction *menuAction(NSString *title, void (^run)(void)) {
    return [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *action) { run(); }];
}

// The vote on a segment as a pull-down, for its row in the editor.
static UIMenu *voteMenu(SGSponsorBlockSegment *segment) {
    NSString *server = SGSponsorBlockServerURL();
    NSMutableArray<UIMenuElement *> *others = [NSMutableArray array];
    for (NSString *category in otherCategories(segment)) {
        [others addObject:menuAction(categoryName(category), ^{ sendVote(server, segment, SGSponsorBlockVoteWrong, category); })];
    }
    return [UIMenu menuWithTitle:voteTitle(server, segment) children:@[
        menuAction(SGL(@"This segment is right"), ^{ sendVote(server, segment, SGSponsorBlockVoteRight, nil); }),
        menuAction(SGL(@"This segment is wrong"), ^{ sendVote(server, segment, SGSponsorBlockVoteWrong, nil); }),
        [UIMenu menuWithTitle:SGL(@"Suggest another category") children:others],
        menuAction(SGL(@"Undo my vote"), ^{ sendVote(server, segment, SGSponsorBlockVoteUndo, nil); }),
    ]];
}

static UIAlertController *actionSheet(NSString *title, NSString *message) {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
    UIView *source = SGTopController().view;
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds), 1, 1);
    sheet.popoverPresentationController.permittedArrowDirections = 0;
    return sheet;
}

static void addAction(UIAlertController *sheet, NSString *title, void (^run)(void)) {
    [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { run(); }]];
}

static void showCategoryVote(NSString *server, SGSponsorBlockSegment *segment) {
    UIAlertController *sheet = actionSheet(SGL(@"Suggest another category"), voteNote(server));
    for (NSString *category in otherCategories(segment)) {
        addAction(sheet, categoryName(category), ^{ sendVote(server, segment, SGSponsorBlockVoteWrong, category); });
    }
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    present(sheet);
}

// The vote asked from the player's banner, which is gone by now and leaves nothing to hang a menu from.
void SGSponsorBlockShowVote(SGSponsorBlockSegment *segment) {
    NSString *server = SGSponsorBlockServerURL();
    UIAlertController *sheet = actionSheet(@"SponsorBlock", voteTitle(server, segment));
    addAction(sheet, SGL(@"This segment is right"), ^{ sendVote(server, segment, SGSponsorBlockVoteRight, nil); });
    addAction(sheet, SGL(@"This segment is wrong"), ^{ sendVote(server, segment, SGSponsorBlockVoteWrong, nil); });
    addAction(sheet, SGL(@"Suggest another category"), ^{ showCategoryVote(server, segment); });
    addAction(sheet, SGL(@"Undo my vote"), ^{ sendVote(server, segment, SGSponsorBlockVoteUndo, nil); });
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    present(sheet);
}

#pragma mark - the confirmation

static const CGFloat kControlsGap = 8;   // over and under them

// A row with controls at its end. At the accessibility sizes they stand under its text, which they left no room beside them.
@interface SGSponsorBlockControlsCell : UITableViewCell
@property (nonatomic, strong) UIView *controls;
@end

@implementation SGSponsorBlockControlsCell

- (void)setControls:(UIView *)controls {
    _controls = controls;
    if (SGAccessibilityTextSize()) [self addSubview:controls];
    else self.accessoryView = controls;
}

- (CGSize)controlsSizeIn:(CGFloat)width {
    if (_controls.superview != self || self.accessoryView == _controls) return CGSizeZero;
    width -= self.layoutMargins.left + self.layoutMargins.right;
    CGSize size = [_controls sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    return CGSizeMake(MIN(ceil(size.width), width), ceil(size.height));
}

- (CGSize)systemLayoutSizeFittingSize:(CGSize)target withHorizontalFittingPriority:(UILayoutPriority)horizontal verticalFittingPriority:(UILayoutPriority)vertical {
    CGSize size = [super systemLayoutSizeFittingSize:target withHorizontalFittingPriority:horizontal verticalFittingPriority:vertical];
    CGFloat controls = [self controlsSizeIn:target.width].height;
    if (controls) size.height += controls + 2 * kControlsGap;
    return size;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = [self controlsSizeIn:self.bounds.size.width];
    if (!size.height) return;
    CGRect content = self.contentView.frame;
    content.size.height = self.bounds.size.height - size.height - 2 * kControlsGap;
    self.contentView.frame = content;
    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = mirrored ? self.bounds.size.width - self.layoutMargins.right - size.width : self.layoutMargins.left;
    _controls.frame = CGRectMake(x, CGRectGetMaxY(content) + kControlsGap, size.width, size.height);
}

@end

static UITableViewCell *valueCell(NSString *title, NSString *value) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = UIListContentConfiguration.valueCellConfiguration;
    content.text = title;
    content.secondaryText = value;
    cell.contentConfiguration = content;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

static UITableViewCell *buttonCell(NSString *title, UIColor *color, BOOL enabled) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = UIListContentConfiguration.cellConfiguration;
    content.text = title;
    content.textProperties.color = enabled ? color ?: SGAccentMark() : UIColor.tertiaryLabelColor;
    cell.contentConfiguration = content;
    cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (enabled ? 0 : UIAccessibilityTraitNotEnabled);
    return cell;
}

// The last step before anything is public. What it shows is what it sends, held from the moment it opened.
@interface SGSponsorBlockConfirm : UITableViewController
@property (nonatomic, copy) NSString *episode, *episodeTitle, *server;
@property (nonatomic) double duration;
@property (nonatomic) SGSponsorBlockDraft *draft;
@end

@implementation SGSponsorBlockConfirm {
    BOOL _sending;
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = SGL(@"Submit segment");
    [NSNotificationCenter.defaultCenter addObserver:self.tableView selector:@selector(reloadData) name:kRequestEnded object:nil];
}

- (NSArray<NSArray<NSString *> *> *)summary {
    NSMutableArray *rows = [NSMutableArray array];
    if (_episodeTitle) [rows addObject:@[SGL(@"Episode"), _episodeTitle]];
    [rows addObject:@[SGL(@"Category"), categoryName(_draft.category)]];
    [rows addObject:@[SGL(@"Action"), actionName(_draft.action)]];
    if (![_draft.action isEqualToString:@"full"]) {
        [rows addObject:@[SGL(@"Start"), timeText(_draft.start)]];
        [rows addObject:@[SGL(@"End"), timeText(_draft.end)]];
    }
    [rows addObject:@[SGL(@"Server"), SGSponsorBlockServerName(_server)]];
    return rows;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return 2;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section ? 1 : self.summary.count;
}

- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    return section ? nil : SGL(@"This segment becomes public in the SponsorBlock database, under a public ID made from your private one. Check the times before you send it.");
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (!path.section) return valueCell(self.summary[path.row][0], self.summary[path.row][1]);
    UITableViewCell *cell = buttonCell(SGL(@"Submit publicly"), nil, !sg_submitting);
    if (_sending) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [spinner startAnimating];
        cell.accessoryView = spinner;
    }
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (!path.section || sg_submitting) return;
    __weak SGSponsorBlockConfirm *weakSelf = self;
    withUserID(_server, ^{ [weakSelf send]; });
}

// Leaving while it sends would lose the answer: the back button, both back swipes and the sheet's swipe down wait.
- (void)hold:(BOOL)held sheet:(UINavigationController *)sheet {
    self.navigationItem.hidesBackButton = held;
    sheet.modalInPresentation = held;
    sheet.interactivePopGestureRecognizer.enabled = !held;
    if (@available(iOS 26.0, *)) sheet.interactiveContentPopGestureRecognizer.enabled = !held;
}

- (void)send {
    if (sg_submitting) return;
    sg_submitting = _sending = YES;
    UINavigationController *sheet = self.navigationController;
    [self hold:YES sheet:sheet];
    [self.tableView reloadData];
    NSURLRequest *request = SGSponsorBlockSubmitRequest(_server, _episode, _draft, _duration, userAgent());
    NSString *episode = _episode;
    SGSponsorBlockDraft *draft = _draft;
    // Held until the answer, so what it blocked is put back.
    SGSponsorBlockSend(request, ^(NSString *problem, BOOL answered) {
        sg_submitting = self->_sending = NO;
        [self hold:NO sheet:sheet];
        BOOL refused = problem && answered;
        // The draft stays unless the server took it; sending again is the user's own tap.
        if (!problem) SGSponsorBlockDeleteDraft(draft, episode);
        // Sent, or perhaps sent: the segments are loaded again, so what arrived is there to see.
        if (!refused) SGSponsorBlockReload();
        [NSNotificationCenter.defaultCenter postNotificationName:kRequestEnded object:nil];
        if (!refused && sheet.topViewController == self) [sheet popViewControllerAnimated:YES];
        if (!problem) showDone(SGL(@"Segment submitted"));
        else if (refused) showResult(SGL(@"Submission Refused"), problem);
        else showResult(SGL(@"Submission Not Confirmed"), [NSString stringWithFormat:@"%@\n\n%@",
                        SGL(@"It is not known whether the segment arrived. Check the submitted segments before you send it again."), problem]);
    });
}

@end

#pragma mark - the timeline

// The episode as one bar: the server's segments, the drafts outlined, and where playback is.
@interface SGSponsorBlockTimeline : UIView
@property (nonatomic) double duration, position;
@property (nonatomic) NSArray<SGSponsorBlockSegment *> *segments;
@property (nonatomic) NSArray<SGSponsorBlockDraft *> *drafts;
@end

@implementation SGSponsorBlockTimeline

- (void)drawRect:(CGRect)rect {
    if (_duration <= 0) return;
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, y = height / 2 - 4;
    [UIColor.tertiarySystemFillColor setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, y, width, 8) cornerRadius:4] fill];
    for (SGSponsorBlockSegment *segment in _segments) {
        if ([segment.actionType isEqualToString:@"full"]) continue;   // no place on the bar
        [SGSponsorBlockCategoryColor(segment.category) setFill];
        UIRectFill(CGRectMake(width * segment.start / _duration, y, MAX(2, width * segment.duration / _duration), 8));
    }
    for (SGSponsorBlockDraft *draft in _drafts) {
        if (draft.start < 0) continue;
        CGRect mark = CGRectMake(width * draft.start / _duration, y - 4, MAX(3, width * (draft.end - draft.start) / _duration), 16);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:mark cornerRadius:2];
        [[SGSponsorBlockCategoryColor(draft.category) colorWithAlphaComponent:0.4] setFill];
        [UIColor.labelColor setStroke];
        [path fill];
        [path stroke];
    }
    [UIColor.labelColor setFill];
    UIRectFill(CGRectMake(MIN(width - 2, width * _position / _duration), 0, 2, height));
}

@end

#pragma mark - the editor

typedef NS_ENUM(NSInteger, SGEditorSection) { SGEditorPlayback, SGEditorDraft, SGEditorDrafts, SGEditorSegments, SGEditorSectionCount };
typedef NS_ENUM(NSInteger, SGEditorRow) { SGRowStart, SGRowEnd, SGRowCategory, SGRowAction, SGRowPreviewStart, SGRowPreviewEnd, SGRowSubmit, SGRowDelete, SGRowNew };

@interface SGSponsorBlockEditorPage : UITableViewController
@end

@implementation SGSponsorBlockEditorPage {
    NSString *_episode, *_episodeTitle;
    double _duration;
    SGSponsorBlockDraft *_draft;   // the one being edited
    NSArray<SGSponsorBlockDraft *> *_drafts;   // the stored ones as the table last saw them
    NSArray<SGSponsorBlockSegment *> *_segments;
    NSString *_segmentsNote;
    SGSponsorBlockTimeline *_timeline;
    UILabel *_clock;
    NSTimer *_timer;
    BOOL _wasPaused, _wasLive;
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"SponsorBlock";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                                                         target:self action:@selector(close)];
    _episode = playingEpisode();
    _episodeTitle = SGPlayerState().track.trackTitle;
    _duration = SGSponsorBlockSkipper.sharedSkipper.episodeDuration;
    _draft = SGSponsorBlockDrafts(_episode).lastObject;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(requestEnded) name:kRequestEnded object:nil];

    _clock = [UILabel new];
    _clock.font = [UIFont monospacedDigitSystemFontOfSize:[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].pointSize weight:UIFontWeightRegular];
    _clock.textColor = UIColor.secondaryLabelColor;
    _clock.textAlignment = NSTextAlignmentCenter;
    _clock.adjustsFontSizeToFitWidth = YES;
    // The clock's row grows with the text size, and the timeline sits under it.
    CGFloat clockHeight = MAX(24, ceil(_clock.font.lineHeight)), timelineTop = 8 + clockHeight;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, timelineTop + 32)];
    _timeline = [[SGSponsorBlockTimeline alloc] initWithFrame:CGRectZero];
    _timeline.backgroundColor = UIColor.clearColor;
    _timeline.contentMode = UIViewContentModeRedraw;
    _timeline.duration = _duration;
    // Constraints, as the table lays its header out at no width first, and autoresized subviews keep the width they gain.
    for (UIView *view in @[_clock, _timeline]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [header addSubview:view];
        NSLayoutConstraint *trailing = [view.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20];
        trailing.priority = UILayoutPriorityRequired - 1;
        [NSLayoutConstraint activateConstraints:@[
            [view.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20], trailing,
            [view.topAnchor constraintEqualToAnchor:header.topAnchor constant:view == _clock ? 4 : timelineTop],
            [view.heightAnchor constraintEqualToConstant:view == _clock ? clockHeight : 24],
        ]];
    }
    self.tableView.tableHeaderView = header;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadSegments];
    [self changed];
    [_timer invalidate];   // a cancelled swipe of the sheet appears again without disappearing
    __weak SGSponsorBlockEditorPage *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { [weakSelf tick]; }];
    _timer.tolerance = 0.025;
    [self tick];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

- (void)close {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (void)loadSegments {
    __weak SGSponsorBlockEditorPage *weakSelf = self;
    [SGSponsorBlockAPI fetchSegmentsForEpisode:_episode categories:SGSponsorBlockAllCategories() actionTypes:@[@"skip", @"mute", @"full"]
                                    completion:^(NSArray<SGSponsorBlockSegment *> *segments, NSError *error) {
        SGSponsorBlockEditorPage *page = weakSelf;
        if (!page || (error && page->_segments.count)) return;   // what is listed stays when it cannot be read again
        page->_segments = segments;
        page->_segmentsNote = error ? SGL(@"Segments could not be loaded. Check your connection, then open this page again.") : segments.count ? nil : SGL(@"No segments for this episode yet.");
        page->_timeline.segments = segments;
        [page.tableView reloadData];
        [page->_timeline setNeedsDisplay];
    }];
}

// Whether the episode this sheet is about is still the one playing; its marks and checks wait when not.
- (BOOL)live {
    return [_episode isEqualToString:playingEpisode()];
}

- (void)tick {
    BOOL live = self.live, paused = SGPlayerState().isPaused;
    _clock.text = live ? [NSString stringWithFormat:@"%@ / %@", timeText(playerPosition()), timeText(_duration)] : SGL(@"Something else is playing");
    _timeline.position = live ? playerPosition() : 0;
    [_timeline setNeedsDisplay];
    if (paused != _wasPaused || live != _wasLive) {
        _wasPaused = paused;
        _wasLive = live;
        [self.tableView reloadData];
    }
}

// The draft as it now is: stored, on the sheet's timeline and on the player's bar.
- (void)stored {
    SGSponsorBlockSaveDraft(_draft, _episode);
    _drafts = SGSponsorBlockDrafts(_episode);
    _timeline.drafts = _drafts;
    [_timeline setNeedsDisplay];
    [SGSponsorBlockOverlay refreshAll];
}

// Reads the drafts again and redraws. One that has been sent or deleted gives way to the newest.
- (void)changed {
    _drafts = SGSponsorBlockDrafts(_episode);
    if (_draft && ![[_drafts valueForKey:@"identifier"] containsObject:_draft.identifier]) _draft = _drafts.lastObject;
    _timeline.drafts = _drafts;
    [_timeline setNeedsDisplay];
    [SGSponsorBlockOverlay refreshAll];
    [self.tableView reloadData];
}

- (void)requestEnded {
    [self loadSegments];
    [self changed];
}

#pragma mark rows

- (NSArray<NSNumber *> *)draftRows {
    if (!_draft) return @[@(SGRowNew)];
    BOOL timed = ![_draft.action isEqualToString:@"full"];
    NSMutableArray *rows = [NSMutableArray array];
    if (timed) [rows addObjectsFromArray:@[@(SGRowStart), @(SGRowEnd)]];
    [rows addObjectsFromArray:@[@(SGRowCategory), @(SGRowAction)]];
    if (timed) [rows addObjectsFromArray:@[@(SGRowPreviewStart), @(SGRowPreviewEnd)]];
    [rows addObjectsFromArray:@[@(SGRowSubmit), @(SGRowDelete), @(SGRowNew)]];
    return rows;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return SGEditorSectionCount;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == SGEditorPlayback) return 1;
    if (section == SGEditorDraft) return self.draftRows.count;
    if (section == SGEditorDrafts) return _drafts.count > 1 ? _drafts.count : 0;
    return _segments.count;
}

- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if (section == SGEditorDraft) return SGL(@"Your segment");
    if (section == SGEditorDrafts) return _drafts.count > 1 ? SGL(@"Drafts") : nil;
    if (section == SGEditorSegments) return SGL(@"Submitted segments");
    return nil;
}

- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if (section == SGEditorDraft) return SGL(@"A draft stays on this phone until you submit or delete it. Vitrine acts only on Skip segments.");
    if (section == SGEditorSegments) return _segmentsNote ?: SGL(@"Tap a segment to vote on it.");
    return nil;
}

// `label` is what the button chooses; the choice it shows is its value.
- (UIButton *)menuButton:(NSArray<NSString *> *)values label:(NSString *)label current:(NSString *)current name:(NSString *(^)(NSString *))name picked:(void (^)(NSString *))picked {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    for (NSString *value in values) {
        UIAction *action = [UIAction actionWithTitle:name(value) image:nil identifier:nil handler:^(UIAction *a) { picked(value); }];
        action.state = [value isEqualToString:current] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    UIButtonConfiguration *configuration = UIButtonConfiguration.plainButtonConfiguration;
    configuration.title = name(current);
    configuration.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"];
    configuration.imagePlacement = NSDirectionalRectEdgeTrailing;
    configuration.imagePadding = 4;
    if (SGAccessibilityTextSize()) {   // under its title, and in line with it
        NSDirectionalEdgeInsets insets = configuration.contentInsets;
        insets.leading = 0;
        configuration.contentInsets = insets;
        // Its rounded corners would cut into the first letters.
        configuration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
        configuration.background.cornerRadius = 0;
    }
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    button.tintColor = SGAccentMark();   // Spotify gives every UIButton its own green
    button.menu = [UIMenu menuWithChildren:actions];
    button.showsMenuAsPrimaryAction = YES;
    button.accessibilityLabel = label;
    button.accessibilityValue = name(current);
    [button sizeToFit];
    return button;
}

- (UITableViewCell *)menuCell:(NSString *)title menu:(UIButton *)menu {
    SGSponsorBlockControlsCell *cell = [[SGSponsorBlockControlsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.contentConfiguration = valueCell(title, nil).contentConfiguration;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.controls = menu;
    return cell;
}

- (void)showTime:(double)time title:(NSString *)title on:(UITableViewCell *)cell {
    UIListContentConfiguration *content = UIListContentConfiguration.subtitleCellConfiguration;
    content.text = title;
    content.secondaryText = timeText(time);
    content.secondaryTextProperties.font = [UIFont monospacedDigitSystemFontOfSize:[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].pointSize weight:UIFontWeightRegular];
    cell.contentConfiguration = content;
}

// Start or End: set to now, or nudge by a tenth of a second (holding a side of the stepper repeats).
- (UITableViewCell *)timeCell:(SGEditorRow)row {
    BOOL start = row == SGRowStart;
    NSString *title = start ? SGL(@"Start") : SGL(@"End");
    double time = start ? _draft.start : _draft.end;
    SGSponsorBlockControlsCell *cell = [[SGSponsorBlockControlsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [self showTime:time title:title on:cell];

    UIButton *now = [UIButton buttonWithConfiguration:UIButtonConfiguration.tintedButtonConfiguration primaryAction:nil];
    now.tintColor = SGAccentMark();
    [now setTitle:SGL(@"Now") forState:UIControlStateNormal];
    now.enabled = self.live;
    now.accessibilityLabel = start ? SGL(@"Set start to now") : SGL(@"Set end to now");
    __weak SGSponsorBlockEditorPage *weakSelf = self;
    [now addAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf mark:start at:playerPosition()]; }] forControlEvents:UIControlEventTouchUpInside];
    [now sizeToFit];

    UIStepper *stepper = [UIStepper new];
    stepper.maximumValue = _duration > 0 ? _duration : 24 * 3600;
    stepper.stepValue = 0.1;
    stepper.value = MAX(0, time);
    stepper.enabled = time >= 0;
    stepper.accessibilityLabel = title;
    __weak UITableViewCell *weakCell = cell;
    [stepper addAction:[UIAction actionWithHandler:^(UIAction *action) {
        SGSponsorBlockEditorPage *page = weakSelf;
        if (!page) return;
        double value = ((UIStepper *)action.sender).value;
        if (start) page->_draft.start = value;
        else page->_draft.end = value;
        // Only this cell's text, the Submit row and the draft's own row under Drafts are redrawn: a reload would take the stepper from under the finger.
        [page showTime:value title:title on:weakCell];
        [page stored];
        NSUInteger submit = [page.draftRows indexOfObject:@(SGRowSubmit)];
        NSMutableArray<NSIndexPath *> *rows = [NSMutableArray arrayWithObject:[NSIndexPath indexPathForRow:submit inSection:SGEditorDraft]];
        if (page->_drafts.count > 1) {
            NSUInteger row = [[page->_drafts valueForKey:@"identifier"] indexOfObject:page->_draft.identifier];
            [rows addObject:[NSIndexPath indexPathForRow:row inSection:SGEditorDrafts]];
        }
        [page.tableView reloadRowsAtIndexPaths:rows withRowAnimation:UITableViewRowAnimationNone];
    }] forControlEvents:UIControlEventValueChanged];

    CGFloat height = MAX(now.bounds.size.height, stepper.bounds.size.height);
    UIView *controls = [[UIView alloc] initWithFrame:CGRectMake(0, 0, now.bounds.size.width + 12 + stepper.bounds.size.width, height)];
    now.center = CGPointMake(now.bounds.size.width / 2, height / 2);
    stepper.center = CGPointMake(controls.bounds.size.width - stepper.bounds.size.width / 2, height / 2);
    [controls addSubview:now];
    [controls addSubview:stepper];
    cell.controls = controls;
    return cell;
}

- (void)mark:(BOOL)start at:(double)time {
    // Something else may have started since the button was drawn: its position is not this episode's.
    if (!self.live) return;
    if (_duration > 0) time = MIN(time, _duration);
    if (start) _draft.start = time;
    else _draft.end = time;
    [self stored];
    [self.tableView reloadData];
}

- (UITableViewCell *)draftCell:(SGEditorRow)row {
    __weak SGSponsorBlockEditorPage *weakSelf = self;
    switch (row) {
        case SGRowStart:
        case SGRowEnd:
            return [self timeCell:row];
        case SGRowCategory: {
            UIButton *menu = [self menuButton:SGSponsorBlockAllCategories() label:SGL(@"Category") current:_draft.category name:^(NSString *c) { return categoryName(c); } picked:^(NSString *category) {
                SGSponsorBlockEditorPage *page = weakSelf;
                if (!page) return;
                page->_draft.category = category;
                if (![SGSponsorBlockActions(category) containsObject:page->_draft.action]) page->_draft.action = SGSponsorBlockActions(category).firstObject;
                [page stored];
                [page.tableView reloadData];
            }];
            return [self menuCell:SGL(@"Category") menu:menu];
        }
        case SGRowAction: {
            UIButton *menu = [self menuButton:SGSponsorBlockActions(_draft.category) label:SGL(@"Action") current:_draft.action name:^(NSString *a) { return actionName(a); } picked:^(NSString *action) {
                SGSponsorBlockEditorPage *page = weakSelf;
                if (!page) return;
                page->_draft.action = action;
                [page stored];
                [page.tableView reloadData];
            }];
            return [self menuCell:SGL(@"Action") menu:menu];
        }
        case SGRowPreviewStart:
            return buttonCell(SGL(@"Play across the start"), nil, self.live && _draft.start >= 0);
        case SGRowPreviewEnd:
            return buttonCell(SGL(@"Play across the end"), nil, self.live && _draft.end >= 0);
        case SGRowSubmit: {
            NSString *problem = SGSponsorBlockDraftProblem(_draft, _duration);
            UITableViewCell *cell = buttonCell(SGL(@"Review and submit"), nil, !problem);
            UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
            content.secondaryText = problem ? SGL(problem) : nil;
            cell.contentConfiguration = content;
            return cell;
        }
        case SGRowDelete:
            return buttonCell(SGL(@"Delete draft"), UIColor.systemRedColor, YES);
        case SGRowNew:
            return buttonCell(SGL(@"Mark a new segment from here"), nil, self.live);
    }
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == SGEditorPlayback) {
        return buttonCell(SGPlayerState().isPaused ? SGL(@"Play") : SGL(@"Pause"), nil, self.live && SGPlayer());
    }
    if (path.section == SGEditorDraft) return [self draftCell:self.draftRows[path.row].integerValue];
    if (path.section == SGEditorDrafts) {
        SGSponsorBlockDraft *draft = _drafts[path.row];
        UITableViewCell *cell = valueCell(categoryName(draft.category), [NSString stringWithFormat:@"%@ – %@", timeText(draft.start), timeText(draft.end)]);
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = [draft.identifier isEqualToString:_draft.identifier] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return cell;
    }
    SGSponsorBlockSegment *segment = _segments[path.row];
    UITableViewCell *cell = valueCell(categoryName(segment.category), segmentText(segment));
    UIImageView *arrows = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.up.chevron.down"]];
    arrows.tintColor = UIColor.tertiaryLabelColor;
    cell.accessoryView = arrows;
    SGRowMenu(cell, categoryName(segment.category), segmentText(segment), voteMenu(segment));
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == SGEditorPlayback) {
        if (!self.live) return;
        if (SGPlayerState().isPaused) [(id<SPTPlayer>)SGPlayer() resume:nil];
        else [(id<SPTPlayer>)SGPlayer() pause:nil];
    } else if (path.section == SGEditorDrafts) {
        _draft = _drafts[path.row];
        [table reloadData];
    } else if (path.section == SGEditorDraft) {
        [self runDraftRow:self.draftRows[path.row].integerValue];
    }
}

- (void)runDraftRow:(SGEditorRow)row {
    if (row == SGRowNew && self.live) {
        _draft = [SGSponsorBlockDraft new];
        [self mark:YES at:playerPosition()];
    } else if ((row == SGRowPreviewStart || row == SGRowPreviewEnd) && self.live) {
        double edge = row == SGRowPreviewStart ? _draft.start : _draft.end;
        if (edge < 0) return;
        SGSponsorBlockSeek(MAX(0, edge - kPreviewLead));
        if (SGPlayerState().isPaused) [(id<SPTPlayer>)SGPlayer() resume:nil];
    } else if (row == SGRowSubmit && !SGSponsorBlockDraftProblem(_draft, _duration)) {
        SGSponsorBlockConfirm *confirm = [SGSponsorBlockConfirm new];
        confirm.episode = _episode;
        confirm.episodeTitle = _episodeTitle;
        confirm.duration = _duration;
        confirm.draft = _draft;
        confirm.server = SGSponsorBlockServerURL();
        [self.navigationController pushViewController:confirm animated:YES];
    } else if (row == SGRowDelete) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Delete Draft?") message:nil preferredStyle:UIAlertControllerStyleAlert];
        __weak SGSponsorBlockEditorPage *weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Delete Draft") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGSponsorBlockEditorPage *page = weakSelf;
            if (!page) return;
            SGSponsorBlockDeleteDraft(page->_draft, page->_episode);
            [page changed];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        present(alert);
    }
}

@end

void SGSponsorBlockShowContribute(void) {
    if (!SGSponsorBlockContributeAvailable()) return;
    UINavigationController *sheet = [[UINavigationController alloc] initWithRootViewController:[SGSponsorBlockEditorPage new]];
    sheet.modalPresentationStyle = UIModalPresentationPageSheet;
    // Half height leaves the player's title and artwork in view; large for the whole list.
    sheet.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
    sheet.sheetPresentationController.prefersGrabberVisible = YES;
    // Opened from the player's ⋯ menu, which is still closing.
    SGPresentDark(sheet);
    SGPresentAfterMenu(sheet);
}
