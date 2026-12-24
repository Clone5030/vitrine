// The Double tap the player page: the grid over a player-shaped preview, a cell tapped to say what a double tap
// there does, under it the switch, the split, the seek step and a reset.
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Gestures.h"

static const CGFloat kPreviewHeight = 260;
static const CGFloat kPreviewRatio = 0.46;   // a phone, standing

static NSString *cellLabel(SGGestureAction action) {
    if (action == SGGestureSeekBack) return [NSString stringWithFormat:@"−%g s", SGGestureStep()];
    if (action == SGGestureSeekForward) return [NSString stringWithFormat:@"+%g s", SGGestureStep()];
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
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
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
    // The drawing of the screen has a fixed size, so its words are as large as the longest one fits its cell.
    UIFont *font = SGCappedFont(SGSubtitleFont(), 15);
    __block CGFloat longest = 1;
    for (UILabel *label in _labels) {
        [label.text enumerateSubstringsInRange:NSMakeRange(0, label.text.length) options:NSStringEnumerationByWords
                                    usingBlock:^(NSString *word, __unused NSRange range, __unused NSRange enclosing, __unused BOOL *stop) {
            longest = MAX(longest, [word sizeWithAttributes:@{NSFontAttributeName: font}].width);
        }];
    }
    font = SGCappedFont(font, MAX(9, font.pointSize * (cellWidth - 2) / longest));
    [_labels enumerateObjectsUsingBlock:^(UILabel *label, NSUInteger index, BOOL *stop) {
        NSInteger column = (NSInteger)index % columns, row = (NSInteger)index / columns;
        label.font = font;
        label.frame = CGRectMake(column * cellWidth, row * cellHeight, cellWidth, cellHeight);
    }];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    NSInteger cell = SGGestureCellAt([tap locationInView:_frame], _frame.bounds.size);
    if (cell >= 0 && self.picked) self.picked(cell);
}

@end

#pragma mark - the page

@interface SGGesturesPage : SGModPage
@property (nonatomic, strong) SGZoneGridView *grid;
@end

@implementation SGGesturesPage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.grid = [[SGZoneGridView alloc] initWithFrame:CGRectZero];
    __weak typeof(self) weakSelf = self;
    self.grid.picked = ^(NSInteger cell) { [weakSelf pickActionFor:cell]; };
    [self leadWithPreview:self.grid below:nil];
    [self showOn:SGFlag(SGKeyGestures, NO)];
}

- (CGFloat)layOutHeaderForWidth:(CGFloat)width {
    self.grid.frame = CGRectMake(0, 12, width, kPreviewHeight);
    return CGRectGetMaxY(self.grid.frame);
}

// The grid scrolls away with the rows.
- (BOOL)previewStays { return NO; }

// The grid waits on the switch as the rows under it do.
- (void)showOn:(BOOL)on {
    self.grid.alpha = on ? 1 : SGWaitingAlpha;
    self.grid.userInteractionEnabled = on;
}

- (void)pickActionFor:(NSInteger)cell {
    NSArray<NSString *> *names = SGGestureActionNames();
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:SGL(@"Double tap here")
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [names enumerateObjectsUsingBlock:^(NSString *name, NSUInteger index, BOOL *stop) {
        [sheet addAction:[UIAlertAction actionWithTitle:SGL(name) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            SGSetGestureZone(cell, (SGGestureAction)index);
            [self.grid reload];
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

@end

UIViewController *SGGesturesSettingsPage(void) {
    __block __weak SGGesturesPage *weakPage;
    SGModRow *on = SGOptionRow(@"Double tap the player", @"Tap a cell to set it", SGKeyGestures);
    on.changed = ^(BOOL value) { [weakPage showOn:value]; };

    SGModRow *split = SGMenuRow(@"Split", SGGestureSplitNames(), ^NSString *{ return SGGestureSplitNames()[(NSUInteger)SGGestureSplit()]; }, ^(NSInteger index) {
        SGSetInt(SGKeyGestureSplit, index);
        [weakPage.grid reload];
    });
    NSMutableArray<NSString *> *steps = [NSMutableArray array];
    for (NSNumber *seconds in SGGestureStepChoices()) [steps addObject:[NSString stringWithFormat:SGL(@"%@ seconds"), seconds]];
    SGModRow *step = SGMenuRow(@"Seek step", steps, ^NSString *{ return steps[(NSUInteger)SGGestureStepChoice()]; }, ^(NSInteger index) {
        SGSetInt(SGKeyGestureStep, index);
        [weakPage.grid reload];
    });
    SGModRow *reset = SGEraseRow(@"Reset gestures", nil, ^{
        SGAskToErase(SGL(@"Reset gestures?"), SGL(@"Every zone goes back to its first gesture."), SGL(@"Reset"), ^{
            SGResetGestureZones();
            [weakPage.grid reload];
        });
    });
    for (SGModRow *row in @[split, step, reset]) row.waitsOn = SGKeyGestures;

    SGGesturesPage *page = [[SGGesturesPage alloc] initWithTitle:@"Double tap the player" intro:nil sections:@[
        SGNotedSection(nil, @[on, split, step], @"Spotify's own buttons keep their taps."),
        SGSection(nil, @[reset]),
    ] footer:nil];
    weakPage = page;
    return page;
}
