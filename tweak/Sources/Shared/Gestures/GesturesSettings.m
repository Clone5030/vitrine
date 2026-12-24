// The Gestures page: the grid over a player-shaped preview, a cell tapped to say what a double tap
// there does, under it the split, the seek step and a reset.
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Gestures.h"

static const CGFloat kPreviewHeight = 260;
static const CGFloat kPreviewRatio = 0.46;   // a phone, standing

static NSString *cellLabel(SGGestureAction action) {
    if (action == SGGestureSeekBack) return [NSString stringWithFormat:@"−%gs", SGGestureStep()];
    if (action == SGGestureSeekForward) return [NSString stringWithFormat:@"+%gs", SGGestureStep()];
    NSArray<NSString *> *names = SGGestureActionNames();
    return action >= 0 && action < (NSInteger)names.count ? SGL(names[(NSUInteger)action]) : @"";
}

#pragma mark - the preview

// The grid the player is read against, drawn at the size of a phone and read the same way, so what
// the page shows and what the double tap does cannot drift apart.
@interface SGZoneGridView : UIView
@property (nonatomic, copy) void (^picked)(NSInteger cell);
- (void)reload;
@end

@implementation SGZoneGridView {
    NSMutableArray<UILabel *> *_labels;
    UIView *_frame;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _labels = [NSMutableArray array];
    _frame = [[UIView alloc] initWithFrame:CGRectZero];
    _frame.layer.cornerRadius = 18;
    _frame.layer.cornerCurve = kCACornerCurveContinuous;
    _frame.layer.borderWidth = 1;
    _frame.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    _frame.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    _frame.clipsToBounds = YES;
    [self addSubview:_frame];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    [_frame addGestureRecognizer:tap];
    [self reload];
    return self;
}

- (void)reload {
    NSArray<NSNumber *> *zones = SGGestureZones();
    while (_labels.count > zones.count) {
        [_labels.lastObject removeFromSuperview];
        [_labels removeLastObject];
    }
    while (_labels.count < zones.count) {
        UILabel *label = [UILabel new];
        label.font = SGCappedFont(SGSubtitleFont(), 15);   // inside a drawing of the screen, of fixed size
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 2;
        label.layer.borderWidth = 0.5;
        label.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
        [_frame addSubview:label];
        [_labels addObject:label];
    }
    [zones enumerateObjectsUsingBlock:^(NSNumber *action, NSUInteger index, BOOL *stop) {
        UILabel *label = self->_labels[index];
        SGGestureAction value = (SGGestureAction)action.integerValue;
        label.text = cellLabel(value);
        label.textColor = value == SGGestureNothing ? SGGrey() : UIColor.whiteColor;
    }];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.bounds.size.height;
    CGFloat width = height * kPreviewRatio;
    UIEdgeInsets sides = SGPageColumnSides(self);
    _frame.frame = CGRectMake((self.bounds.size.width + sides.left - sides.right - width) / 2, 0, width, height);

    NSInteger columns, rows;
    SGGestureGrid(&columns, &rows);
    CGFloat cellWidth = width / columns, cellHeight = height / rows;
    [_labels enumerateObjectsUsingBlock:^(UILabel *label, NSUInteger index, BOOL *stop) {
        NSInteger column = (NSInteger)index % columns, row = (NSInteger)index / columns;
        label.frame = CGRectMake(column * cellWidth, row * cellHeight, cellWidth, cellHeight);
    }];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    NSInteger cell = SGGestureCellAt([tap locationInView:_frame], _frame.bounds.size);
    if (cell >= 0 && self.picked) self.picked(cell);
}

@end

#pragma mark - the page

@interface SGGesturesPage : SGPage
@end

@implementation SGGesturesPage {
    SGZoneGridView *_grid;
    UIView *_header;
    UIView *_footer;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Gestures");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _grid = [[SGZoneGridView alloc] initWithFrame:CGRectMake(0, 12, 0, kPreviewHeight)];
    __weak typeof(self) weakSelf = self;
    _grid.picked = ^(NSInteger cell) { [weakSelf pickActionFor:cell]; };
    // The table sets its header's width itself, and the grid follows it, so the header never has to
    // be handed back during layout: doing that lays the table out again and never settles.
    _grid.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, kPreviewHeight + 24)];
    _header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_header addSubview:_grid];
    self.tableView.tableHeaderView = _header;
    _footer = SGNote(@"Spotify's own buttons keep their taps.");
    self.tableView.tableFooterView = _footer;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    SGFitNote(self.tableView, _footer, 16, 24);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)refresh {
    [_grid reload];
    [self.tableView reloadData];
}

- (void)pickActionFor:(NSInteger)cell {
    NSArray<NSString *> *names = SGGestureActionNames();
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(@"Double tap here")
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [names enumerateObjectsUsingBlock:^(NSString *name, NSUInteger index, BOOL *stop) {
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(name) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            SGSetGestureZone(cell, (SGGestureAction)index);
            [self refresh];
        }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    // Over the middle of the page: hung from the grid, the list had room for all but its last rows and did not show it.
    sheet.popoverPresentationController.sourceView = self.view.window;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.window.bounds), CGRectGetMidY(self.view.window.bounds), 0, 0);
    sheet.popoverPresentationController.permittedArrowDirections = 0;
    SGPresentDark(sheet);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return 4;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 1: return (NSInteger)SGGestureSplitNames().count;
        case 2: return (NSInteger)SGGestureStepChoices().count;
        default: return 1;
    }
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    if (section == 1) return SGSectionHeader(table, @"Split");
    if (section == 2) return SGSectionHeader(table, @"Seek step");
    return nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return section == 1 || section == 2 ? SGSectionHeaderHeight() : SGSectionGap;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    // The choice rows set their own traits, so they keep cells of their own that no other row resets.
    UITableViewCell *cell = SGDequeueCell(table, path.section == 1 || path.section == 2 ? @"gestureChoice" : @"gesture");
    switch (path.section) {
        case 0: {
            SGFillCell(cell, SGL(@"Double tap the player"), SGL(@"Tap a cell to set it"), nil, nil);
            UISwitch *toggle = [UISwitch new];
            toggle.onTintColor = SGGreen();
            toggle.on = SGFlag(SGKeyGestures, NO);
            [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case 1:
        case 2: {
            BOOL split = path.section == 1;
            NSString *title = split ? SGL(SGGestureSplitNames()[(NSUInteger)path.row])
                                    : [NSString stringWithFormat:SGL(@"%@ seconds"), SGGestureStepChoices()[(NSUInteger)path.row]];
            SGFillCell(cell, title, nil, nil, nil);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            SGCheckCell(cell, path.row == (split ? SGGestureSplit() : SGGestureStepChoice()), SGGreen());
            break;
        }
        default:
            SGFillCell(cell, SGL(@"Start over"), nil, nil, @"arrow.uturn.backward");
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
    }
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == 1) SGSetInt(SGKeyGestureSplit, path.row);
    else if (path.section == 2) SGSetInt(SGKeyGestureStep, path.row);
    else if (path.section == 3) SGResetGestureZones();
    else return;
    [self refresh];
}

- (void)toggled:(UISwitch *)toggle {
    SGSetEnabled(SGKeyGestures, toggle.on);
}

@end

UIViewController *SGGesturesSettingsPage(void) {
    return [SGGesturesPage new];
}
