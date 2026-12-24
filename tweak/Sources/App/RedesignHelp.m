#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "RedesignHelp.h"

static NSString *offText(void) { return SGL(@"Spotify's look keeps Spotify's screens and has more options for them."); }
static NSString *onText(void) { return SGL(@"Vitrine's own Liquid Glass look, close to Apple Music."); }
static NSString *bothText(void) { return SGL(@"Each look keeps its own settings."); }

NSArray<NSString *> *SGRedesignHelpTerms(void) {
    return @[offText(), onText(), bothText()];
}

#pragma mark - the drawings

// Drawn on a page of 150 x 293 points, whatever size the sheet has room for. No cover, name or logo of anyone's.
static const CGSize kPage = {150, 293};
static const CGFloat kCorner = 19;

static UIColor *rgb(NSInteger value) { return SGColorRGB(value); }
static UIColor *white(CGFloat alpha) { return [UIColor colorWithWhite:1 alpha:alpha]; }

static void fill(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat corner, UIColor *color) {
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:corner] fill];
}

static void symbol(NSString *name, CGFloat x, CGFloat y, CGFloat size, UIColor *color) {
    UIImage *image = [[UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold]]
        imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    [image drawAtPoint:CGPointMake(x - image.size.width / 2, y - image.size.height / 2)];
}

static UIColor *coverColor(NSInteger index) {
    static const NSInteger colors[] = {0x5B4FC7, 0xD9774B, 0x2F8F83, 0xB8456F, 0x3F6FB5, 0xA98B3C};
    return rgb(colors[index % 6]);
}

// Spotify's library: the avatar and the filters, six rows with green check marks, the AI pill, a player bar, four tabs.
static void drawSpotify(void) {
    fill(0, 0, 150, 293, 0, rgb(0x121212));
    fill(10, 22, 16, 16, 8, rgb(0xE08A5B));
    CGFloat x = 32;
    for (NSNumber *width in @[@36, @30, @34]) {
        fill(x, 22, width.doubleValue, 16, 8, rgb(0x2A2A2A));
        fill(x + 8, 28.5, width.doubleValue - 16, 3, 1.5, white(0.85));
        x += width.doubleValue + 5;
    }
    for (NSInteger i = 0; i < 6; i++) {
        CGFloat y = 50 + i * 30;
        fill(10, y, 24, 24, i == 1 ? 12 : 2, coverColor(i));
        fill(41, y + 6, 58 - (i % 3) * 9, 4, 2, white(0.92));
        fill(41, y + 15, 40 + (i % 2) * 8, 3, 1.5, white(0.4));
        symbol(@"checkmark.circle.fill", 134, y + 12, 8, rgb(0x1ED760));
    }
    fill(104, 208, 36, 16, 8, rgb(0x1ED760));
    symbol(@"sparkles", 113, 216, 7, UIColor.blackColor);
    fill(120, 214.5, 13, 3, 1.5, UIColor.blackColor);
    fill(5, 229, 140, 26, 5, rgb(0x5C1F2E));
    fill(9, 233, 18, 18, 2, coverColor(3));
    fill(33, 237, 50, 3.5, 1.75, white(0.92));
    fill(33, 244.5, 34, 3, 1.5, white(0.5));
    symbol(@"play.fill", 134, 242, 9, UIColor.whiteColor);
    NSArray<NSString *> *tabs = @[@"house.fill", @"magnifyingglass", @"books.vertical.fill", @"plus"];
    for (NSUInteger i = 0; i < 4; i++) {
        CGFloat middle = 22 + i * 35.3;
        symbol(tabs[i], middle, 268, 9, white(i == 2 ? 1 : 0.6));
        fill(middle - 8, 278, 16, 2.5, 1.25, white(i == 2 ? 0.9 : 0.45));
    }
}

static void glass(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:h / 2];
    [rgb(0x2B2B2E) setFill];
    [shape fill];
    [white(0.22) setStroke];
    shape.lineWidth = 0.75;
    [shape stroke];
}

// The redesign's library: black, a large title, rows, a glass mini player, a glass tab bar and its round search button.
static void drawRedesign(void) {
    fill(0, 0, 150, 293, 0, UIColor.blackColor);
    fill(12, 34, 62, 11, 3, UIColor.whiteColor);
    for (NSInteger i = 0; i < 6; i++) {
        CGFloat y = 58 + i * 32;
        fill(12, y, 26, 26, 5, coverColor(i + 2));
        fill(46, y + 7, 62 - (i % 3) * 10, 4, 2, white(0.92));
        fill(46, y + 16, 38 + (i % 2) * 9, 3, 1.5, white(0.4));
        fill(46, y + 28.5, 104, 0.5, 0, white(0.14));
    }
    glass(8, 222, 134, 25);
    fill(15, 226.5, 16, 16, 4, coverColor(3));
    fill(37, 233, 48, 3.5, 1.75, white(0.92));
    symbol(@"play.fill", 112, 234.5, 8, UIColor.whiteColor);
    symbol(@"forward.fill", 128, 234.5, 8, UIColor.whiteColor);
    glass(8, 253, 101, 29);
    glass(113, 253, 29, 29);
    fill(74, 255.5, 32, 24, 12, white(0.16));
    NSArray<NSString *> *tabs = @[@"house.fill", @"square.grid.2x2.fill", @"books.vertical.fill"];
    for (NSUInteger i = 0; i < 3; i++) symbol(tabs[i], 27 + i * 31.5, 267.5, 9.5, i == 2 ? SGColorRGB(0x37F200) : UIColor.whiteColor);
    symbol(@"magnifyingglass", 127.5, 267.5, 9.5, UIColor.whiteColor);
}

static UIImage *drawing(BOOL redesign, CGFloat width) {
    CGFloat scale = width / kPage.width;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width, kPage.height * scale)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextScaleCTM(context.CGContext, scale, scale);
        [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, kPage} cornerRadius:kCorner] addClip];
        if (redesign) drawRedesign();
        else drawSpotify();
        // The black page keeps an edge on the sheet's gray.
        UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:CGRectInset((CGRect){CGPointZero, kPage}, 0.5, 0.5) cornerRadius:kCorner - 0.5];
        [white(0.12) setStroke];
        [edge stroke];
    }];
}

#pragma mark - one look

// The drawing in its ring when the switch stands on it, its name, and what it is. VoiceOver reads the words as one.
@interface SGLookColumn : UIView
@end

@implementation SGLookColumn {
    BOOL _redesign, _chosen;
    UIImageView *_picture;
    UIView *_ring;
    UILabel *_name, *_text;
}

static UILabel *centered(NSString *text, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.textColor = color;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    return label;
}

static UIFont *scaled(CGFloat size, UIFontWeight weight) {
    return [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
}

- (instancetype)initWithRedesign:(BOOL)redesign chosen:(BOOL)chosen {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _redesign = redesign;
    _chosen = chosen;
    _picture = [UIImageView new];
    _ring = [UIView new];
    _ring.layer.borderWidth = 2.5;
    _ring.layer.borderColor = SGAccentMark().CGColor;
    _ring.layer.cornerCurve = kCACornerCurveCircular;
    _ring.hidden = !chosen;
    _name = centered(SGL(redesign ? @"On" : @"Off"), UIColor.whiteColor);
    _text = centered(redesign ? onText() : offText(), UIColor.whiteColor);
    for (UIView *view in @[_picture, _ring, _name, _text]) [self addSubview:view];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@. %@", _name.text, _text.text];
    self.accessibilityTraits = UIAccessibilityTraitStaticText | (chosen ? UIAccessibilityTraitSelected : 0);
    return self;
}

// Lays the column out at `width` with a drawing `picture` wide, and returns its height.
- (CGFloat)layOutAtWidth:(CGFloat)width picture:(CGFloat)picture {
    if (_picture.image.size.width != picture) _picture.image = drawing(_redesign, picture);
    CGFloat height = kPage.height * picture / kPage.width;
    _picture.frame = CGRectMake((width - picture) / 2, 5, picture, height);
    _ring.frame = CGRectInset(_picture.frame, -5, -5);
    _ring.layer.cornerRadius = kCorner * picture / kPage.width + 5;
    _name.font = scaled(15, UIFontWeightSemibold);
    _text.font = scaled(13, UIFontWeightRegular);
    CGFloat y = CGRectGetMaxY(_picture.frame) + 14, name = ceil([_name sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _name.frame = CGRectMake(0, y, width, name);
    y += name + 4;
    CGFloat text = ceil([_text sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _text.frame = CGRectMake(0, y, width, text);
    return y + text;
}

@end

#pragma mark - the sheet

@interface SGRedesignHelp : UIViewController
@end

@implementation SGRedesignHelp {
    UIScrollView *_scroll;
    UILabel *_title, *_last;
    UIView *_line;
    SGLookColumn *_off, *_on;
    CGFloat _height;   // of the content, which the sheet takes
}

static const CGFloat kSide = 24, kGap = 20;

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    // iOS 26 gives a sheet its own glass.
    if (@available(iOS 26.0, *)) {} else self.view.backgroundColor = SGCardBackground();
    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.view addSubview:_scroll];
    _title = centered(SGL(@"Redesigned UI"), UIColor.whiteColor);
    _title.accessibilityTraits = UIAccessibilityTraitHeader;
    BOOL redesign = SGRedesignedUIStored();
    _off = [[SGLookColumn alloc] initWithRedesign:NO chosen:!redesign];
    _on = [[SGLookColumn alloc] initWithRedesign:YES chosen:redesign];
    _line = [UIView new];
    _line.backgroundColor = white(0.12);
    _last = centered(bothText(), SGGrey());
    for (UIView *view in @[_title, _off, _on, _line, _last]) [_scroll addSubview:view];
}

- (CGFloat)contentHeight {
    return _height;
}

// At the accessibility text sizes the looks stand under each other and the sheet scrolls.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat side = kSide + MAX(safe.left, safe.right), width = self.view.bounds.size.width - 2 * side;
    if (width <= 0) return;
    _title.font = scaled(20, UIFontWeightBold);
    _last.font = scaled(13, UIFontWeightRegular);
    CGFloat y = 32, title = ceil([_title sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _title.frame = CGRectMake(side, y, width, title);
    y += title + 18;
    if (SGAccessibilityTextSize()) {
        for (SGLookColumn *column in @[_off, _on]) {
            CGFloat height = [column layOutAtWidth:width picture:MIN(kPage.width, width - 10)];
            column.frame = CGRectMake(side, y, width, height);
            y += height + 28;
        }
    } else {
        // On a wide screen the two stay together in the middle.
        CGFloat column = MIN(220, (width - kGap) / 2), picture = MIN(kPage.width, column), left = (self.view.bounds.size.width - 2 * column - kGap) / 2;
        CGFloat height = 0;
        for (SGLookColumn *each in @[_off, _on]) height = MAX(height, [each layOutAtWidth:column picture:picture]);
        _off.frame = CGRectMake(left, y, column, height);
        _on.frame = CGRectMake(left + column + kGap, y, column, height);
        y += height + 20;
    }
    _line.frame = CGRectMake(side, y, width, 1 / UIScreen.mainScreen.scale);
    y += 16;
    CGFloat last = ceil([_last sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _last.frame = CGRectMake(side, y, width, last);
    y += last + 40;
    _scroll.contentSize = CGSizeMake(self.view.bounds.size.width, y);
    if (y == _height) return;
    _height = y;
    [self.sheetPresentationController invalidateDetents];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (![previous.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) [self.view setNeedsLayout];
}

- (BOOL)accessibilityPerformEscape {
    [self dismissViewControllerAnimated:YES completion:nil];
    return YES;
}

@end

void SGShowRedesignHelp(void) {
    UIViewController *top = SGTopController();
    if (!top) return;
    SGRedesignHelp *help = [SGRedesignHelp new];
    SGPresentDark(help);
    UISheetPresentationController *sheet = help.sheetPresentationController;
    // Measured at the width the sheet will have, so it comes up at its height rather than growing to it.
    help.view.frame = top.view.window.bounds;
    [help.view layoutIfNeeded];
    __weak SGRedesignHelp *weakHelp = help;
    sheet.detents = @[[UISheetPresentationControllerDetent customDetentWithIdentifier:@"content" resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
        // A detent leaves out the safe area at the bottom, which the 40 pt under the text already cover.
        CGFloat height = weakHelp.contentHeight - weakHelp.view.safeAreaInsets.bottom;
        return MIN(MAX(height, 200), context.maximumDetentValue);
    }]];
    sheet.prefersGrabberVisible = YES;
    [top presentViewController:help animated:YES completion:nil];
}
