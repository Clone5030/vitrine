#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Core/SGLanguage.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "SGRAccent.h"
#import "SGRHeaderInfo.h"
#import "SGRLogo.h"
#import "SGRLogoEditor.h"
#import "SGRLogoTrim.h"
#import "SGRTokens.h"

static const CGFloat kPopoverWidth = 360, kTrimHeight = 210;
static NSString *const kFit = @"fit";

#pragma mark - a page of the sheet

// As tall as its rows, which the sheet and the popover follow; translucent cards, as the sheet's glass is the background.
@class SGRLogoEditor;
@interface SGRLogoPage : SGModPage
@property (nonatomic, readonly) CGFloat fitted;   // with the title's bar; 0 until the rows are laid out
@end

@interface SGRLogoPage ()
@property (nonatomic, readonly) SGRLogoEditor *editor;   // the sheet's first page
@end

@interface SGRLogoEditor : SGRLogoPage
@property (nonatomic, weak) SGRHeaderInfo *info;
@property (nonatomic, copy) void (^closed)(SGRLogoLook look, BOOL keep);   // nil once it has run
@property (nonatomic) SGRLogoLook look;
@property (nonatomic, strong) SGRLogoFiles *files;
@property (nonatomic, copy) NSString *fault;   // why there are none, told once the sheet is up
- (void)showHeader;
- (void)end:(BOOL)keep;
@end

@implementation SGRLogoPage

- (SGRLogoEditor *)editor {
    return (SGRLogoEditor *)self.navigationController.viewControllers.firstObject;
}

// The sheet lies over Spotify's bars.
- (void)updateSettingsInsets {
}

// Taken down by something else than its buttons (a link that opens another page): the same as closed.
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    UINavigationController *nav = self.navigationController;
    if (nav.isBeingDismissed || (nav && !nav.presentingViewController)) [self.editor end:NO];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = UIColor.clearColor;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *table = self.tableView;
    CGFloat height = table.contentSize.height;
    UIEdgeInsets insets = table.adjustedContentInset;
    if (@available(iOS 26, *)) {
        // Where all rows fit, nothing goes under the title, and the edge there is only a line across the sheet's glass.
        BOOL fits = height <= table.bounds.size.height - insets.top - insets.bottom + 1;
        if (table.topEdgeEffect.hidden != fits) table.topEdgeEffect.hidden = fits;
    }
    CGFloat fitted = ceil(height + insets.top);   // the title's bar over the rows
    if (height <= 0 || fitted == _fitted) return;
    _fitted = fitted;
    [self fit];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self fit];
}

- (void)fit {
    if (self.navigationController.topViewController != self || _fitted <= 0) return;
    self.navigationController.preferredContentSize = CGSizeMake(kPopoverWidth, _fitted);
    UISheetPresentationController *sheet = self.navigationController.modalPresentationStyle == UIModalPresentationPopover ? nil
        : self.navigationController.sheetPresentationController;
    [sheet animateChanges:^{ [sheet invalidateDetents]; }];
    // Once the sheet is where the change takes it.
    dispatch_async(dispatch_get_main_queue(), ^{ [self.editor showHeader]; });
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    cell.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

@end

#pragma mark - the colors

// In the order of the row's cards.
static const NSInteger kColors[] = {SGRLogoOriginal, 0xFFFFFF, 0x000000, SGRLogoAccent};
static const NSInteger kCustom = 4;

static NSInteger colorIndex(NSInteger color) {
    for (NSInteger i = 0; i < kCustom; i++) if (kColors[i] == color) return i;
    return kCustom;
}

// Filled to the edge: the card rounds the corners, as far as the outline here.
static UIImage *swatch(NSInteger index, CGSize size) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect all = (CGRect){CGPointZero, size};
        if (index > 0 && index < kCustom) {
            [index == 3 ? SGRAccent() : SGColorRGB(kColors[index]) setFill];
            [context fillRect:all];
            // Black on the dark sheet needs an outline.
            [[UIColor colorWithWhite:1 alpha:0.3] setStroke];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(all, 0.5, 0.5) cornerRadius:size.width * 0.12] stroke];
            return;
        }
        if (index == kCustom) {
            CGPoint center = CGPointMake(size.width / 2, size.height / 2);
            for (int i = 0; i < 36; i++) {
                UIBezierPath *wedge = [UIBezierPath bezierPathWithArcCenter:center radius:size.width * 0.71 startAngle:i * M_PI / 18
                                                                  endAngle:(i + 1.3) * M_PI / 18 clockwise:YES];
                [wedge addLineToPoint:center];
                [[UIColor colorWithHue:i / 36.0 saturation:0.85 brightness:1 alpha:1] setFill];
                [wedge fill];
            }
            return;
        }
        UIImage *photo = [[UIImage systemImageNamed:@"photo"] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [[UIColor colorWithWhite:1 alpha:0.15] setFill];
        [context fillRect:all];
        CGFloat wide = size.width * 0.5, tall = wide * photo.size.height / photo.size.width;
        [photo drawInRect:CGRectMake((size.width - wide) / 2, (size.height - tall) / 2, wide, tall)];
    }];
}

#pragma mark - the editor

@implementation SGRLogoEditor {
    SGRLogo *_logo;             // as last drawn
    BOOL _drawing, _again;
    __weak SGRLogoTrimView *_trimView;
    BOOL _up;                   // the sheet has come up: before that nothing can dismiss it
    BOOL _scrolled;             // the page was moved up for its logo to be seen over the sheet
    CGFloat _from;              // from there
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(cancel)];
    // Spotify's bars tint everything white, the fill of this button and the mark on it both.
    UIColor *ink = SGBelowiOS26() ? SGRAccent() : SGRInkOnAccent(SGRAccent());
    UIImage *mark = [[UIImage systemImageNamed:@"checkmark"] imageWithTintColor:ink renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithImage:mark style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    done.tintColor = SGRAccent();
    done.accessibilityLabel = SGL(@"Done");
    done.enabled = self.files != nil;
    self.navigationItem.rightBarButtonItem = done;
    if (self.files) return [self begin];
    UIActivityIndicatorView *wait = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    wait.accessibilityLabel = SGL(@"Reading the picture");
    [wait startAnimating];
    self.tableView.backgroundView = wait;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _up = YES;
    [self showHeader];
    [self tellFault];
}

- (void)tellFault {
    NSString *fault = self.fault;
    if (!fault || !_up || !self.closed) return;
    [self close:NO then:^{ SGShowNotice(nil, SGL(@"Picture not used"), fault); }];
}

- (void)begin {
    self.tableView.backgroundView = nil;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    [self replaceSettingsSections:[self sections]];
    [self draw];
}

- (NSArray<SGModSection *> *)sections {
    __weak SGRLogoEditor *weakSelf = self;
    SGModRow *color = SGPictureRow(@"Color", @[@"Original", @"White", @"Black", @"Accent", @"Custom"],
        ^NSInteger { return colorIndex(weakSelf.look.color); }, ^(NSInteger index) {
            if (index == kCustom) [weakSelf pickColor];
            else [weakSelf setColor:kColors[index]];
        }, ^UIImage *(NSInteger index, CGSize size) { return swatch(index, size); });
    color.pictureSize = CGSizeMake(36, 36);
    color.visible = ^BOOL { return weakSelf.clear; };
    SGModRow *custom = SGStatActionRow(@"Custom color", nil, ^NSString * { return [NSString stringWithFormat:@"#%06lX", (long)weakSelf.look.color]; },
                                       ^{ [weakSelf pickColor]; });
    custom.visible = ^BOOL { return weakSelf.clear && colorIndex(weakSelf.look.color) == kCustom; };
    custom.swatch = ^UIColor * { return SGColorRGB(MAX(0, weakSelf.look.color)); };

    CGFloat most = self.info ? self.info.titleImageMostScale : SGRLogoLargest;
    SGModRow *size = SGSliderRow(@"Size", nil, SGRLogoSmallest, most, 0.05, ^double { return MIN(weakSelf.look.size, most); }, ^(double value) {
        [weakSelf setSize:value];
    }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value * 100]; });
    if (most > 1) size.neutral = @1;
    SGModRow *place = SGSliderRow(@"Position", nil, -1, 1, 0.05, ^double { return weakSelf.look.place; }, ^(double value) {
        [weakSelf setPlace:value];
    }, ^NSString *(double value) {
        if (fabs(value) < 0.01) return SGL(@"Middle");
        return [NSString stringWithFormat:value < 0 ? SGL(@"%.0f%% left") : SGL(@"%.0f%% right"), fabs(value) * 100];
    });
    place.neutral = @0;
    // Beside a cover, on a phone on its side, a logo starts where the lines under it do.
    place.visible = ^BOOL { return !weakSelf.info.leading; };

    SGModRow *trim = SGPageRow(@"Trim", ^UIViewController * { return [weakSelf trimPage]; });
    trim.visible = ^BOOL { return [weakSelf drawn]; };
    SGModRow *background = SGSegmentRow(@"Background", nil, @[@"Removed", @"Kept"], ^NSInteger { return weakSelf.look.background; },
                                        ^(NSInteger index) { [weakSelf setBackground:index == 1]; });
    background.visible = ^BOOL { return !weakSelf.files.isMoving && weakSelf.files.hasWhole; };
    return @[SGSection(nil, @[color, custom, size, place, trim, background])];
}

- (BOOL)drawn {
    return _logo != nil;
}

- (BOOL)clear {
    return _logo.clear;
}

#pragma mark the header

// Drawn off the main thread, one at a time; whatever changed meanwhile is drawn once after it.
- (void)draw {
    if (_drawing) {
        _again = YES;
        return;
    }
    _drawing = YES;
    SGRLogoFiles *files = self.files;
    SGRLogoLook look = self.look;
    UIColor *accent = SGRAccent();
    __weak SGRLogoEditor *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        SGRLogo *logo = SGRLogoMake(files, look, accent);
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf drew:logo]; });
    });
}

- (void)drew:(SGRLogo *)logo {
    _drawing = NO;
    if (!self.closed) return;   // the header is the page's again
    if (_again) {
        _again = NO;
        [self draw];
        return;
    }
    if (!logo) return;
    // The size and the place may have moved on since.
    logo.size = self.look.size;
    logo.place = self.look.place;
    _logo = logo;
    SGRDrawLogo(self.info, logo);
    _trimView.trim = logo.trim;
    [self refreshVisibility];
    [self showHeader];
}

- (void)setColor:(NSInteger)color {
    _look.color = color;
    [self refreshVisibility];
    [self readValues];
    [self draw];
}

- (void)setSize:(CGFloat)size {
    _look.size = size;
    self.info.titleImageScale = size;
}

- (void)setPlace:(CGFloat)place {
    _look.place = place;
    self.info.titleImagePlace = place;
}

- (void)setBackground:(BOOL)background {
    _look.background = background;
    [self draw];
}

- (void)setTrim:(CGRect)trim {
    _look.trim = trim;
    [self draw];
}

- (void)pickColor {
    __weak SGRLogoEditor *weakSelf = self;
    SGPickColor(SGL(@"Custom color"), self.look.color >= 0 ? self.look.color : SGRAccentRGB(), ^(NSInteger rgb) {
        [weakSelf setColor:rgb];
        [weakSelf.tableView reloadData];
    });
}

// The slider of the place runs from left to right in every language, as the place does.
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    [super tableView:table willDisplayCell:cell forRowAtIndexPath:path];
    UISlider *slider = (UISlider *)SGFirstView(cell, ^BOOL(UIView *view) { return [view isKindOfClass:UISlider.class]; });
    slider.semanticContentAttribute = slider.minimumValue < 0 ? UISemanticContentAttributeForceLeftToRight : UISemanticContentAttributeUnspecified;
}

// On a small phone the sheet comes up over the logo: the page goes up by as much.
- (void)showHeader {
    UIView *logo = self.info.titleView;
    UIView *sheet = self.navigationController.view;
    if (!_up || !_logo || !self.closed || !logo.window || !sheet.window || self.navigationController.modalPresentationStyle == UIModalPresentationPopover) return;
    [logo.superview.superview layoutIfNeeded];
    CGFloat over = CGRectGetMaxY([logo convertRect:logo.bounds toView:nil]) + 16 - CGRectGetMinY([sheet convertRect:sheet.bounds toView:nil]);
    UIScrollView *list = [self list];
    if (over <= 0 || !list) return;
    if (!_scrolled) _from = list.contentOffset.y;
    _scrolled = YES;
    [list setContentOffset:CGPointMake(list.contentOffset.x, list.contentOffset.y + over) animated:!SGRReduceMotion()];
}

- (UIScrollView *)list {
    UIView *list = self.info;
    while (list && ![list isKindOfClass:UIScrollView.class]) list = list.superview;
    return (UIScrollView *)list;
}

#pragma mark the trim

- (UIViewController *)trimPage {
    SGRLogoTrimView *view = [SGRLogoTrimView new];
    view.trim = CGRectIsNull(self.look.trim) ? _logo.trim : self.look.trim;
    _trimView = view;
    __weak SGRLogoEditor *weakSelf = self;
    view.changed = ^(CGRect trim) { [weakSelf setTrim:trim]; };
    __weak SGRLogoTrimView *weakView = view;
    SGRLogoFiles *files = self.files;
    BOOL background = self.look.background;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *picture = SGRLogoUntrimmed(files, background);
        dispatch_async(dispatch_get_main_queue(), ^{ weakView.picture = picture; });
    });
    SGModRow *row = [SGModRow new];
    row.title = @"Trim";
    row.cell = ^UITableViewCell *(UITableView *table) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:view];
        NSLayoutConstraint *height = [view.heightAnchor constraintEqualToConstant:kTrimHeight];
        height.priority = UILayoutPriorityDefaultHigh;   // gives way to the height the table tries first
        [NSLayoutConstraint activateConstraints:@[
            height,
            [view.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
            [view.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
            [view.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
            [view.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
        ]];
        return cell;
    };
    NSArray *rows = @[
        row,
        SGActionRow(@"Trim to the visible part", nil, ^{ [weakSelf setTrim:CGRectNull]; }),
        SGActionRow(@"Show the whole picture", nil, ^{ [weakSelf setTrim:CGRectMake(0, 0, 1, 1)]; }),
    ];
    return [[SGRLogoPage alloc] initWithTitle:@"Trim" intro:nil sections:@[SGSection(nil, rows)] footer:nil];
}

#pragma mark the end

- (void)done {
    [self close:YES then:nil];
}

- (void)cancel {
    [self close:NO then:nil];
}

- (void)close:(BOOL)keep then:(void (^)(void))gone {
    if (!self.closed) return;
    [self.navigationController.presentingViewController dismissViewControllerAnimated:YES completion:gone];
    [self end:keep];
}

- (void)end:(BOOL)keep {
    void (^closed)(SGRLogoLook, BOOL) = self.closed;
    if (!closed) return;
    self.closed = nil;
    UIScrollView *list = _scrolled ? [self list] : nil;
    if (list.contentOffset.y > _from && !list.isDragging && !list.isDecelerating) {
        [list setContentOffset:CGPointMake(list.contentOffset.x, _from) animated:!SGRReduceMotion()];
    }
    closed(self.look, keep);
}

@end

UIViewController *SGRPresentLogoEditor(SGRHeaderInfo *info, SGRLogoFiles *files, SGRLogoLook look, void (^closed)(SGRLogoLook look, BOOL keep)) {
    SGRLogoEditor *editor = [[SGRLogoEditor alloc] initWithTitle:@"Edit logo" intro:nil sections:@[] footer:nil];
    editor.info = info;
    editor.files = files;
    editor.look = look;
    editor.closed = closed;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.view.backgroundColor = UIColor.clearColor;
    // Only the two buttons close it: a swipe would leave open whether the changes are kept.
    nav.modalInPresentation = YES;
    nav.preferredContentSize = CGSizeMake(kPopoverWidth, 320);
    UITraitCollection *traits = info.traitCollection;
    if (info.window && (traits.horizontalSizeClass == UIUserInterfaceSizeClassRegular || traits.verticalSizeClass == UIUserInterfaceSizeClassCompact)) {
        SGPresentPopover(nav, info.titleView);
        return nav;
    }
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    SGPresentDark(nav);
    UISheetPresentationController *sheet = nav.sheetPresentationController;
    __weak UINavigationController *weakNav = nav;
    sheet.detents = @[[UISheetPresentationControllerDetent customDetentWithIdentifier:kFit resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
        CGFloat fitted = ((SGRLogoPage *)weakNav.topViewController).fitted;
        return MIN(fitted > 0 ? fitted : 320, context.maximumDetentValue * 0.6);
    }]];
    sheet.largestUndimmedDetentIdentifier = kFit;
    sheet.prefersScrollingExpandsWhenScrolledToEdge = NO;   // a slider dragged near the top does not grow it
    SGPresentAfterMenu(nav);
    return nav;
}

void SGRLogoEditorTake(UIViewController *controller, SGRLogoFiles *files, NSString *fault) {
    SGRLogoEditor *editor = ((UINavigationController *)controller).viewControllers.firstObject;
    if (!editor) return;
    if (files) {
        editor.files = files;
        [editor loadViewIfNeeded];
        [editor begin];
        return;
    }
    editor.fault = fault;
    [editor tellFault];
}
