#import <CoreText/SFNTLayoutTypes.h>
#import "SGModPage.h"
#import "SGMotion.h"
#import "SGPageStyle.h"
#import "SGPictureCell.h"
#import "SGGlowSwitch.h"
#import "SGRestartBar.h"
#import "Core/SGCore.h"

NSString *const SGRestartNote = @"Changes apply after you restart Spotify.";

@implementation SGModRow {
    NSMutableDictionary<NSString *, UIImage *> *_drawn;
}
- (NSMutableDictionary<NSString *, UIImage *> *)drawn { return _drawn ?: (_drawn = [NSMutableDictionary dictionary]); }
@end

@implementation SGModSection
@end

SGModRow *SGSwitchRow(NSString *title, NSString *subtitle, NSString *key) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.key = key;
    row.defaultOn = YES;
    return row;
}

SGModRow *SGHideRow(NSString *title, NSString *subtitle, NSString *key) {
    SGModRow *row = SGSwitchRow(title, subtitle, key);
    row.defaultOn = NO;
    return row;
}

SGModRow *SGShownRow(NSString *title, NSString *subtitle, NSString *hideKey) {
    SGModRow *row = SGHideRow(title, subtitle, hideKey);
    row.inverted = YES;
    row.searchTerms = @[@"Hide"];   // "hide shuffle" finds Shuffle
    return row;
}

SGModRow *SGHiddenAtFirstRow(NSString *title, NSString *subtitle, NSString *hideKey) {
    SGModRow *row = SGShownRow(title, subtitle, hideKey);
    row.defaultOn = YES;
    return row;
}

SGModRow *SGFormerly(SGModRow *row, NSString *name) {
    // A page's old name is a result of its own: search terms would make the page read as a choice.
    if (row.page && !row.searchTerms) row.searchAliases = [row.searchAliases ?: @[] arrayByAddingObject:name];
    else row.searchTerms = [row.searchTerms ?: @[] arrayByAddingObject:name];
    return row;
}

SGModRow *SGOptionRow(NSString *title, NSString *subtitle, NSString *key) {
    SGModRow *row = SGSwitchRow(title, subtitle, key);
    row.defaultOn = NO;
    return row;
}

SGModRow *SGFlagRow(NSString *title, NSString *key) {
    SGModRow *row = SGHideRow(title, nil, key);
    row.flag = YES;
    return row;
}

SGModRow *SGKillRow(NSString *title, NSString *key) {
    SGModRow *row = SGFlagRow(title, key);
    row.forceOff = YES;
    return row;
}

// The kill row the other way round: on while Spotify's own value stands, off while the flag is forced off.
SGModRow *SGShownFlagRow(NSString *title, NSString *key) {
    SGModRow *row = SGKillRow(title, key);
    row.inverted = YES;
    row.searchTerms = @[@"Hide"];
    return row;
}

SGModRow *SGStatRow(NSString *title, NSString *(^value)(void)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.value = value;
    return row;
}

SGModRow *SGActionRow(NSString *title, NSString *subtitle, void (^action)(void)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.action = action;
    return row;
}

SGModRow *SGWithStyle(SGModRow *row, SGActionStyle style) {
    row.actionStyle = style;
    return row;
}

SGModRow *SGEraseRow(NSString *title, NSString *subtitle, void (^action)(void)) {
    return SGWithStyle(SGActionRow(title, subtitle, action), SGActionStyleErase);
}

// Red, with a warning symbol. SGFillCell tints the title and the symbol; the cell below takes the
// color down to the subtitle too, so the whole row reads as the warning it is.
SGModRow *SGWarningRow(NSString *title, NSString *subtitle, void (^action)(void)) {
    SGModRow *row = SGActionRow(title, subtitle, action);
    row.color = SGRed();
    row.symbol = @"exclamationmark.triangle.fill";
    return row;
}

// No subtitle: a list of pages reads as a list, not as a wall of explanations.
SGModRow *SGPageRow(NSString *title, UIViewController *(^page)(void)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.page = page;
    return row;
}

SGModRow *SGIndexedPageRow(NSString *title, UIViewController *(^page)(void)) {
    SGModRow *row = SGPageRow(title, page);
    row.searchChildren = YES;
    return row;
}

SGModRow *SGSliderRow(NSString *title, NSString *subtitle, double minimum, double maximum, double step,
                      double (^get)(void), void (^set)(double value), NSString *(^format)(double value)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.minimum = minimum;
    row.maximum = maximum;
    row.step = step;
    row.number = get;
    row.setNumber = set;
    row.format = format;
    return row;
}

SGModRow *SGSegmentRow(NSString *title, NSString *subtitle, NSArray<NSString *> *segments,
                       NSInteger (^get)(void), void (^set)(NSInteger index)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.segments = segments;
    row.segmentIndex = get;
    row.setSegmentIndex = set;
    return row;
}

// The page builds the button and its menu (-menuButtonFor:), since it is the page that reads the rows again.
SGModRow *SGMenuRow(NSString *title, NSArray<NSString *> *choices, NSString *(^value)(void), void (^chosen)(NSInteger index)) {
    SGModRow *row = SGStatRow(title, value);
    row.menu = choices;
    row.chosen = chosen;
    return row;
}

static NSString *pickedName(NSArray<NSString *> *choices, NSString *key, NSInteger fallback) {
    NSInteger index = SGInt(key, fallback);
    return index >= 0 && index < (NSInteger)choices.count ? choices[(NSUInteger)index] : choices.firstObject;
}

SGModRow *SGPickRow(NSString *title, NSString *subtitle, NSString *key, NSArray<NSString *> *choices, NSInteger fallback) {
    SGModRow *row = SGMenuRow(title, choices, ^NSString *{ return pickedName(choices, key, fallback); }, nil);
    row.subtitle = subtitle;
    row.menuKey = key;
    row.menuFallback = fallback;
    return row;
}

#pragma mark - the color sheet

// Holds the picker's callback for as long as the sheet is up: the checkmark is the one way a color is stored.
// The sheet itself is held too, until it is closed: iOS dismisses it while the eyedropper is out, keeps no hold on it, and
// presents it again after, which throws once it is gone.
@interface SGColorSheet : NSObject <UIAdaptivePresentationControllerDelegate>
@property (nonatomic, strong) UINavigationController *nav;
@property (nonatomic, weak) UIColorPickerViewController *picker;
@property (nonatomic, copy) void (^picked)(NSInteger rgb);
@end

static SGColorSheet *sg_colorSheet;

@implementation SGColorSheet

- (void)close {
    [self.nav dismissViewControllerAnimated:YES completion:nil];
    if (sg_colorSheet == self) sg_colorSheet = nil;
}

// Swiped down. The eyedropper's dismissal does not come here.
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentation {
    if (sg_colorSheet == self) sg_colorSheet = nil;
}

- (void)confirm {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [self.picker.selectedColor getRed:&r green:&g blue:&b alpha:&a];
    NSInteger rgb = (lround(MIN(1, MAX(0, r)) * 255) << 16) | (lround(MIN(1, MAX(0, g)) * 255) << 8) | lround(MIN(1, MAX(0, b)) * 255);
    void (^picked)(NSInteger rgb) = self.picked;
    [self close];
    if (picked) picked(rgb);
}

- (void)cancel {
    [self close];
}

@end

// Made from a CGColor: either look's accent hooks swap Spotify's green as UIColor makes it from components, and
// this color has to stay the one asked for, Spotify's green included, to show what a preset is.
UIColor *SGColorRGB(NSInteger rgb) {
    CGColorRef cg = CGColorCreateSRGB(((rgb >> 16) & 0xFF) / 255.0, ((rgb >> 8) & 0xFF) / 255.0, (rgb & 0xFF) / 255.0, 1);
    UIColor *color = [UIColor colorWithCGColor:cg];
    CGColorRelease(cg);
    return color;
}

void SGPickColor(NSString *title, NSInteger initial, void (^picked)(NSInteger rgb)) {
    UIColorPickerViewController *picker = [UIColorPickerViewController new];
    picker.navigationItem.title = SGL(title);
    picker.supportsAlpha = NO;
    picker.selectedColor = SGColorRGB(initial);
    SGColorSheet *sheet = [SGColorSheet new];
    sheet.picker = picker;
    sheet.picked = picked;
    // From iOS 26 on Spotify's white tint fills this button: the mark on it is black, not the same white.
    UIImage *mark = [[UIImage systemImageNamed:@"checkmark"] imageWithTintColor:SGBelowiOS26() ? UIColor.whiteColor : UIColor.blackColor
                                                                  renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithImage:mark style:UIBarButtonItemStyleDone target:sheet action:@selector(confirm)];
    done.tintColor = UIColor.whiteColor;
    done.accessibilityLabel = SGL(@"Done");
    done.tintColor = SGAccentMark();   // the white it inherits hides the checkmark
    picker.navigationItem.rightBarButtonItem = done;
    // Inside a navigation controller the picker drops its own close button, so the bar carries one.
    picker.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:sheet action:@selector(cancel)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    SGPresentDark(nav);
    SGGlassSheet(nav);
    // As tall as the picker: at full height the system draws a sheet solid.
    nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent customDetentWithIdentifier:@"color"
        resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) { return MIN(620, context.maximumDetentValue); }]];
    nav.presentationController.delegate = sheet;
    sheet.nav = nav;
    sg_colorSheet = sheet;
    [SGTopController() presentViewController:nav animated:YES completion:nil];
}

SGModRow *SGLinkRow(NSString *title, NSString *subtitle, NSString *url) {
    return SGWithStyle(SGActionRow(title, subtitle, ^{ SGOpenURL(url); }), SGActionStyleLeave);
}

// A value on the right and a tap: the Updates row reads its status out of About/Update.m every tick,
// and a tap asks the site again instead of waiting for the six hour cache to lapse.
SGModRow *SGStatActionRow(NSString *title, NSString *subtitle, NSString *(^value)(void), void (^action)(void)) {
    SGModRow *row = [SGModRow new];
    row.title = title;
    row.subtitle = subtitle;
    row.value = value;
    row.action = action;
    return row;
}

SGModSection *SGSection(NSString *title, NSArray<SGModRow *> *rows) {
    SGModSection *s = [SGModSection new];
    s.title = title;
    s.rows = rows;
    return s;
}

SGModSection *SGNotedSection(NSString *title, NSArray<SGModRow *> *rows, NSString *footer) {
    SGModSection *s = SGSection(title, rows);
    s.footer = footer;
    return s;
}

SGModRow *SGWithSymbol(SGModRow *row, NSString *symbol) {
    row.symbol = symbol;
    return row;
}

SGModRow *SGWithPartSymbol(SGModRow *row, NSString *symbol) {
    row.showsSymbol = YES;
    return SGWithSymbol(row, symbol);
}

SGModRow *SGWithTile(SGModRow *row, NSString *symbol, UIColor *color) {
    row.tint = color;
    return SGWithSymbol(row, symbol);
}

SGModRow *SGNeedsRestart(SGModRow *row) {
    row.needsRestart = YES;
    return row;
}

SGModRow *SGAppliesAtOnce(SGModRow *row) {
    row.appliesAtOnce = YES;
    return row;
}

SGModRow *SGMotionRow(SGModRow *row) {
    row.changed = ^(BOOL on) { [NSNotificationCenter.defaultCenter postNotificationName:SGMotionChangedNotification object:nil]; };
    return SGAppliesAtOnce(row);
}

// What a page row carrying a value shows on the right: the value, then the chevron, the same
// distance apart as Spotify's own rows keep them.
// A value never takes more than this much of the row, so a long one ends in "…" and leaves the title its room.

// What a row's value reads, in the app language where it is a line of the table (a choice's name, "Off"); a
// count or a name the user gave is no such line and reads as it is.
static NSString *shownValue(SGModRow *row) {
    return SGL(row.value());
}

static NSString *shownSubtitle(SGModRow *row) {
    return row.subtitleTranslated ? row.subtitle : SGL(row.subtitle);
}

// At the accessibility sizes a row's value goes under its title (stackedValue), and the accessories that
// would carry it beside the title show none.
static NSString *stackedValue(SGModRow *row) {
    NSString *value = shownValue(row) ?: @"";
    return row.subtitle.length ? [NSString stringWithFormat:@"%@\n%@", shownSubtitle(row), value] : value;
}

static UIView *endOf(UITableViewCell *cell) {
    return SGEndWithoutInfo(cell.accessoryView);
}

// A row whose value stands before a chevron: a page, or an editor.
static BOOL opensWithValue(SGModRow *row) {
    return row.value && !row.menu && (row.page || (row.action && row.actionStyle == SGActionStyleEdit));
}

static char kUnderKey;   // on a cell, whether it was laid out with its value under the title

static BOOL hasInfo(SGModRow *row) {
    return row.info || row.looks || row.help;
}

// Whether the row's value stands under its title and not at its end: at the accessibility sizes, and where it is too
// wide for the end, which cut it and squeezed the title beside it. A switch's row has no value at its end.
static BOOL valueGoesUnder(SGModRow *row) {
    if (!row.value) return NO;
    if (SGAccessibilityTextSize()) return YES;
    return !row.key && SGValueTooWide(shownValue(row), hasInfo(row));
}

static UIColor *titleColor(SGModRow *row) {
    if (row.color || !row.action || row.page || row.checked) return row.color;
    switch (row.actionStyle) {
        case SGActionStyleDo: case SGActionStyleLeave: return SGAccentMark();
        case SGActionStyleErase: return SGRed();
        default: return nil;
    }
}

// "New" on the accent, in the subtitles' size, 6pt across and 2pt up and down.
static UIImage *newCapsule(void) {
    NSString *text = SGL(@"New");
    NSDictionary *look = @{NSFontAttributeName: [UIFont systemFontOfSize:SGSubtitleFont().pointSize weight:UIFontWeightSemibold], NSForegroundColorAttributeName: SGOnAccent()};
    CGSize size = [text sizeWithAttributes:look];
    CGRect box = CGRectMake(0, 0, ceil(size.width) + 12, ceil(size.height) + 4);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [SGGreen() setFill];
        [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:box.size.height / 2] fill];
        [text drawAtPoint:CGPointMake(6, 2) withAttributes:look];
    }];
}

// The row's title with the capsule right after it, or nil when both would not fit the card beside `accessory`: the
// title keeps its room. 16pt lie on either side of the accessory.
static NSAttributedString *titleWithCapsule(SGModRow *row, UITableView *table, BOOL tile, UIView *accessory) {
    UIFont *font = SGTitleFont();
    NSTextAttachment *capsule = [NSTextAttachment new];
    capsule.image = newCapsule();
    CGSize size = capsule.image.size;
    capsule.bounds = CGRectMake(0, (font.capHeight - size.height) / 2, size.width, size.height);
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:[SGL(row.title) stringByAppendingString:@" "]];
    [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:capsule]];
    [title addAttribute:NSFontAttributeName value:font range:NSMakeRange(0, title.length)];
    if (SGAccessibilityTextSize()) return title;   // there it wraps
    CGFloat card = table.bounds.size.width - table.layoutMargins.left - table.layoutMargins.right;
    return (tile ? SGTileRowInset : 16) + ceil(title.size.width) + 16 + accessory.bounds.size.width + 16 <= card ? title : nil;
}

// What a row with a value and no page shows on the right: the value, after a swatch of the row's color
// when it has one, rounded like the cards and edged with a hairline so a dark color still shows on them.
// The swatch is drawn into an image, past the accent hooks on layer backgrounds (see SGColorRGB).
static UIView *valueView(SGModRow *row) {
    UILabel *label = SGValueLabel(shownValue(row));
    if (!row.swatch) return label;
    CGFloat side = 16, height = MAX(side, label.bounds.size.height);
    UIColor *fill = row.swatch();
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [fill setFill];
        [context fillRect:CGRectMake(0, 0, side, side)];
    }];
    UIImageView *swatch = [[UIImageView alloc] initWithImage:image];
    swatch.frame = CGRectMake(0, (height - side) / 2, side, side);
    swatch.clipsToBounds = YES;
    swatch.layer.cornerRadius = 4;
    swatch.layer.cornerCurve = kCACornerCurveContinuous;
    swatch.layer.borderWidth = 1 / UIScreen.mainScreen.scale;
    swatch.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, side + 8 + label.bounds.size.width, height)];
    label.center = CGPointMake(side + 8 + label.bounds.size.width / 2, height / 2);
    [box addSubview:swatch];
    [box addSubview:label];
    return box;
}

// On means the row's own override is in place; anything else, including the opposite override
// somebody set from the All flags page, reads as off.
static BOOL flagRowOn(SGModRow *row) {
    id value = SGFlagOverride(row.key);
    return value && [value boolValue] != row.forceOff;
}

// A flag something of the mod's forces (Core/SGFlagForce.h: the redesign, the ad blocking): its row
// shows what is forced and takes no touch, so the flag has one place to change.
static BOOL flagRowLocked(SGModRow *row) {
    return row.flag && SGLockedFlagValue(row.key, NULL) != nil;
}

// What a locked row shows: the forced value, read the row's way, so a Disable Canvas row reads on
// while Canvas is forced off.
static BOOL lockedRowOn(SGModRow *row) {
    id value = SGLockedFlagValue(row.key, NULL);
    return value ? [value boolValue] != row.forceOff : YES;
}

#pragma mark - the slider row

// On the row's step, counted from its minimum, without the float noise of getting there.
static double snapped(SGModRow *row, double value) {
    if (row.step > 0) value = row.minimum + round(round((value - row.minimum) / row.step) * row.step * 1e6) / 1e6;
    return MAX(row.minimum, MIN(row.maximum, value));
}

// Figures that do not shift sideways as they change, in whatever face the titles are in.
static UIFont *tabular(UIFont *font) {
    UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorByAddingAttributes:@{
        UIFontDescriptorFeatureSettingsAttribute: @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType),
                                                     UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}],
    }];
    return [UIFont fontWithDescriptor:descriptor size:font.pointSize];
}

// A step at a time for VoiceOver, or a twentieth of the range where the steps are too fine to swipe through.
@interface SGModSlider : UISlider
@property (nonatomic) float spokenStep;
@end

@implementation SGModSlider

- (void)accessibilityIncrement {
    self.value += self.spokenStep;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)accessibilityDecrement {
    self.value -= self.spokenStep;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end

// The Audio effects page's slider row (Shared/AudioEffects/AudioEffectsPage.m), for any page: the title and the
// value over a slider in the accent color, a subtitle between them when there is one, each step stored
// as the thumb reaches it.
@interface SGModSliderCell : UITableViewCell
+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width;
- (void)showRow:(SGModRow *)row;
// The number again, after something else on the page changed it (a Reset row); never under a finger.
- (void)readNumber;
@end

@implementation SGModSliderCell {
    SGModRow *_row;
    UILabel *_title, *_subtitle, *_value;
    SGModSlider *_slider;
    double _shown;
    BOOL _detents;   // few enough steps that the thumb jumps between them as it is dragged
    UIView *_dot;
    UISelectionFeedbackGenerator *_tick;
}

static const CGFloat kSliderTop = 12, kSliderGap = 6, kSliderHeight = 28, kSliderBottom = 10, kNeutralDot = 4;

// The text is as tall as Dynamic Type makes it at the cell's width, less its 16pt sides.
+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width {
    return kSliderTop + SGSliderTextHeight(SGL(row.title), shownSubtitle(row), width - 32) + kSliderGap + kSliderHeight + kSliderBottom;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    SGSeparatorFrom(self, 16);   // from the text, on the widest iPhones too
    _title = [UILabel new];
    _title.textColor = UIColor.whiteColor;
    _title.isAccessibilityElement = NO;
    _subtitle = [UILabel new];
    _subtitle.textColor = SGGrey();
    _subtitle.isAccessibilityElement = NO;
    _value = [UILabel new];
    _value.textColor = SGGrey();
    _value.textAlignment = NSTextAlignmentRight;
    _value.isAccessibilityElement = NO;
    _slider = [SGModSlider new];
    _slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.16];
    [_slider addTarget:self action:@selector(moved) forControlEvents:UIControlEventValueChanged];
    [_slider addTarget:self action:@selector(released) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_slider addTarget:self action:@selector(touched) forControlEvents:UIControlEventTouchDown];
    _dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kNeutralDot, kNeutralDot)];
    _dot.backgroundColor = SGGrey();
    _dot.layer.cornerRadius = kNeutralDot / 2;
    for (UIView *view in @[_title, _subtitle, _value, _slider, _dot]) [self.contentView addSubview:view];
    return self;
}

- (void)showRow:(SGModRow *)row {
    _row = row;
    _dot.hidden = !row.neutral;
    _slider.enabled = YES;   // a row waiting on a switch turns it off again (showWaiting)
    _slider.userInteractionEnabled = YES;
    NSInteger count = row.step > 0 ? (NSInteger)lround((row.maximum - row.minimum) / row.step) : 0;
    _detents = count > 0 && count <= 24;
    _title.font = SGTitleFont();
    _subtitle.font = SGSubtitleFont();
    _value.font = tabular(SGTitleFont());
    _title.text = SGL(row.title);
    _subtitle.text = shownSubtitle(row);
    _subtitle.hidden = !row.subtitle;
    _slider.minimumTrackTintColor = SGAccentFill();
    _slider.minimumValue = (float)row.minimum;
    _slider.maximumValue = (float)row.maximum;
    _slider.spokenStep = (float)(count > 0 && count <= 40 ? row.step : snapped(row, row.minimum + (row.maximum - row.minimum) / 20) - row.minimum);
    _shown = snapped(row, row.number());
    _slider.value = (float)_shown;
    _slider.accessibilityLabel = SGL(row.title);
    _slider.accessibilityHint = shownSubtitle(row);
    [self showValue];
}

- (void)showValue {
    _value.text = _row.format ? _row.format(_shown) : [NSString stringWithFormat:@"%g", _shown];
    _slider.accessibilityValue = _value.text;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width, side = 16;
    CGFloat y = SGLayOutSliderText(_title, _value, _subtitle, side, kSliderTop, width - 2 * side);
    _slider.frame = CGRectMake(side, y + kSliderGap, width - 2 * side, kSliderHeight);
    if (!_row.neutral) return;
    CGRect bounds = _slider.bounds;
    CGRect thumb = [_slider thumbRectForBounds:bounds trackRect:[_slider trackRectForBounds:bounds] value:_row.neutral.floatValue];
    _dot.center = CGPointMake(side + CGRectGetMidX(thumb), CGRectGetMaxY(_slider.frame) + kNeutralDot / 2);
}

- (void)touched {
    if (!_row.neutral) return;
    _tick = [UISelectionFeedbackGenerator new];
    [_tick prepare];
}

- (void)moved {
    double value = snapped(_row, _slider.value), neutral = _row.neutral.doubleValue;
    // Three quarters of a step to either side, so the numbers next to it are still in reach.
    BOOL caught = _row.neutral && _slider.isTracking && fabs(_slider.value - neutral) < _row.step * 0.75;
    if (caught) value = neutral;
    if (_detents || caught) _slider.value = (float)value;
    if (value == _shown) return;
    _shown = value;
    if (caught) [_tick selectionChanged];
    if (_row.setNumber) _row.setNumber(value);
    [self showValue];
}

- (void)released {
    [_slider setValue:(float)_shown animated:YES];
}

- (void)readNumber {
    if (!_row.number || _slider.isTracking) return;
    double value = snapped(_row, _row.number());
    if (value == _shown) return;
    _shown = value;
    [_slider setValue:(float)value animated:YES];
    [self showValue];
}

@end

@interface SGModSegmentCell : UITableViewCell
+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width;
- (void)showRow:(SGModRow *)row;
- (void)readSegment;
@end

@implementation SGModSegmentCell {
    SGModRow *_row;
    UILabel *_title;
    UILabel *_subtitle;
    UIButton *_colorButton;
    UISegmentedControl *_segmentedControl;
    UIColor *_lastSwatchColor;
}

static const CGFloat kSegmentTop = 11, kSegmentSubGap = 3, kSegmentGap = 9, kSegmentBottom = 11;
static const CGFloat kColorDotSize = 22, kTarget = 44;   // what the dot answers a touch in

// Drawn past the accent hooks on layer backgrounds (see SGColorRGB).
static UIImage *colorDotImage(UIColor *fill, CGFloat side) {
    UIImage *dot = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat hairline = 1 / UIScreen.mainScreen.scale;
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0, 0, side, side), hairline / 2, hairline / 2)];
        circle.lineWidth = hairline;
        [fill setFill];
        [circle fill];
        [[UIColor colorWithWhite:1 alpha:0.35] setStroke];
        [circle stroke];
    }];
    return [dot imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

+ (CGFloat)heightFor:(SGModRow *)row width:(CGFloat)width {
    CGFloat contentWidth = width - 32;
    CGFloat titleW = row.swatch ? (contentWidth - kColorDotSize - 8.0) : contentWidth;
    CGFloat titleH = SGAccessibilityTextSize()
        ? ceil([SGL(row.title) boundingRectWithSize:CGSizeMake(MAX(1, titleW), CGFLOAT_MAX)
                                       options:NSStringDrawingUsesLineFragmentOrigin
                                    attributes:@{NSFontAttributeName: SGTitleFont()}
                                       context:nil].size.height)
        : ceil(SGTitleFont().lineHeight);
    CGFloat subH = 0;
    if (row.subtitle.length > 0) {
        subH = kSegmentSubGap + SGSliderTextHeight(@"", shownSubtitle(row), contentWidth);
    }
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSString *segment in row.segments) [titles addObject:SGL(segment)];
    return kSegmentTop + titleH + subH + kSegmentGap + SGSegmentsHeight(titles, contentWidth) + kSegmentBottom;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    SGSeparatorFrom(self, 16);

    _title = [UILabel new];
    _title.textColor = UIColor.whiteColor;
    _title.isAccessibilityElement = NO;

    _subtitle = [UILabel new];
    _subtitle.textColor = SGGrey();
    _subtitle.isAccessibilityElement = NO;

    _colorButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _colorButton.accessibilityLabel = SGL(@"Choose color");
    [_colorButton addTarget:self action:@selector(colorTapped) forControlEvents:UIControlEventTouchUpInside];

    _segmentedControl = [UISegmentedControl new];
    [_segmentedControl addTarget:self action:@selector(segmentChanged) forControlEvents:UIControlEventValueChanged];

    for (UIView *v in @[_title, _subtitle, _colorButton, _segmentedControl]) {
        [self.contentView addSubview:v];
    }
    return self;
}

- (void)showRow:(SGModRow *)row {
    _row = row;
    _segmentedControl.enabled = YES;
    _segmentedControl.userInteractionEnabled = YES;
    _colorButton.enabled = YES;
    _colorButton.userInteractionEnabled = YES;
    _title.font = SGTitleFont();
    _subtitle.font = SGSubtitleFont();
    _title.text = SGL(row.title);
    _subtitle.text = shownSubtitle(row);
    _subtitle.hidden = (row.subtitle.length == 0);

    [_segmentedControl removeAllSegments];
    for (NSUInteger i = 0; i < row.segments.count; i++) {
        [_segmentedControl insertSegmentWithTitle:SGL(row.segments[i]) atIndex:i animated:NO];
    }
    NSInteger sel = row.segmentIndex ? row.segmentIndex() : 0;
    if (sel >= 0 && sel < (NSInteger)row.segments.count) {
        _segmentedControl.selectedSegmentIndex = sel;
    } else {
        _segmentedControl.selectedSegmentIndex = UISegmentedControlNoSegment;
    }

    _segmentedControl.accessibilityLabel = SGL(row.title);
    _segmentedControl.accessibilityHint = shownSubtitle(row);

    _title.numberOfLines = SGAccessibilityTextSize() ? 0 : 1;
    _subtitle.numberOfLines = 0;

    if (row.swatch) {
        _colorButton.hidden = NO;
        UIColor *swatch = row.swatch();
        if (![_lastSwatchColor isEqual:swatch]) {
            _lastSwatchColor = swatch;
            [_colorButton setImage:colorDotImage(swatch, kColorDotSize) forState:UIControlStateNormal];
        }
        _colorButton.accessibilityLabel = [NSString stringWithFormat:SGL(@"%@ color"), SGL(row.title)];
    } else {
        _colorButton.hidden = YES;
        _lastSwatchColor = nil;
    }

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat side = 16.0;
    CGFloat contentWidth = width - 2 * side;

    CGFloat y = kSegmentTop;
    CGFloat lineH = ceil(SGTitleFont().lineHeight);

    if (_row.swatch) {
        _colorButton.hidden = NO;
        // Centered on the dot; the segments below lie over its foot and keep their own touches.
        _colorButton.frame = CGRectMake(width - side - (kColorDotSize + kTarget) / 2, y + (lineH - kTarget) / 2, kTarget, kTarget);
        CGFloat titleW = (width - side - kColorDotSize - 8.0) - side;
        CGFloat titleH = SGAccessibilityTextSize() ? ceil([_title sizeThatFits:CGSizeMake(MAX(1, titleW), CGFLOAT_MAX)].height) : lineH;
        _title.frame = CGRectMake(side, y, titleW, titleH);
        y += titleH;
    } else {
        _colorButton.hidden = YES;
        CGFloat titleH = SGAccessibilityTextSize() ? ceil([_title sizeThatFits:CGSizeMake(MAX(1, contentWidth), CGFLOAT_MAX)].height) : lineH;
        _title.frame = CGRectMake(side, y, contentWidth, titleH);
        y += titleH;
    }

    if (_row.subtitle.length > 0) {
        y += kSegmentSubGap;
        CGSize subSize = [_subtitle sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)];
        _subtitle.frame = CGRectMake(side, y, contentWidth, ceil(subSize.height));
        y += ceil(subSize.height);
    }

    y += kSegmentGap;
    _segmentedControl.frame = CGRectMake(side, y, contentWidth, SGFitSegments(_segmentedControl, contentWidth));
}

- (void)segmentChanged {
    NSInteger index = _segmentedControl.selectedSegmentIndex;
    if (_row.setSegmentIndex) _row.setSegmentIndex(index);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)colorTapped {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (_row.colorAction) {
        _row.colorAction();
    } else if (_row.action) {
        _row.action();
    }
}

- (void)readSegment {
    if (!_row.segmentIndex) return;
    NSInteger sel = _row.segmentIndex();
    _segmentedControl.selectedSegmentIndex = (sel >= 0 && sel < (NSInteger)_row.segments.count) ? sel : UISegmentedControlNoSegment;
    if (_row.swatch) {
        UIColor *swatch = _row.swatch();
        if (![_lastSwatchColor isEqual:swatch]) {
            _lastSwatchColor = swatch;
            [_colorButton setImage:colorDotImage(swatch, kColorDotSize) forState:UIControlStateNormal];
        }
    }
}
@end

// A drawing of the player's part a row is about, a little over the 13 pt title, and the column it is centered in.
static const CGFloat kPartSymbol = 15, kPartSymbolBox = 22;

#pragma mark - rows waiting on a switch

static NSArray<UIView *> *controlsIn(UITableViewCell *cell) {
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithArray:cell.contentView.subviews];
    if (cell.accessoryView) {
        [views addObject:cell.accessoryView];
        [views addObjectsFromArray:cell.accessoryView.subviews];
    }
    return [views filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UIView *view, NSDictionary *bindings) {
        return [view isKindOfClass:UIControl.class];
    }]];
}

// The whole row, its value and chevron with it. The gray lines go white first, or they would be the dimmer for it.
static void showDim(UITableViewCell *cell, BOOL dim) {
    if (dim && [cell.contentConfiguration isKindOfClass:UIListContentConfiguration.class]) {
        UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
        content.secondaryTextProperties.color = UIColor.whiteColor;
        cell.contentConfiguration = content;   // before the fade: a new content view starts bright
    }
    cell.contentView.alpha = dim ? SGWaitingAlpha : 1;
    SGSetEndAlpha(cell, dim ? SGWaitingAlpha : 1);
}

// A row waiting on a switch reads dimmed, the way a control that is off does, and its own switch, slider or
// button takes no touch, so a tap lands on the row and nudges the switch it waits on instead (-nudgeAt:).
static void showWaiting(UITableViewCell *cell, BOOL waiting, NSString *switchTitle) {
    showDim(cell, waiting);
    cell.accessibilityHint = waiting && switchTitle ? [NSString stringWithFormat:SGL(@"Turn on %@ first."), SGL(switchTitle)] : nil;
    if (!waiting) return;
    for (UIControl *control in controlsIn(cell)) {
        control.userInteractionEnabled = NO;
        // A button's own disabled gray on top of the row's fade would leave a menu's value far dimmer than its title.
        if ([control isKindOfClass:UIButton.class]) control.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
        else control.enabled = NO;
    }
}

#pragma mark - a page that leads with a preview

static const CGFloat kLeadFade = 24;
// The most of the room between the bars a preview may keep: the tallest, Live Activity's, stays on a 6.1-inch iPhone.
static const CGFloat kLeadMost = 0.56;

// The header of such a page. Its lead, the part that stays, goes past the header's foot as the rows scroll, and takes
// the touches there: none reach a row that is under it.
@interface SGLeadHeader : UIView
@property (nonatomic, strong) UIView *lead;
@end

@implementation SGLeadHeader
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return point.y < MAX(CGRectGetMaxY(self.bounds), CGRectGetMaxY(self.lead.frame));
}
@end

#pragma mark - the page

// The rows whose page or section is marked as waiting for a restart. The mark is not shown: the restart bar says it.
static void markRestartRows(NSArray<SGModSection *> *sections, BOOL page) {
    for (SGModSection *section in sections) {
        if (!page && ![section.footer isEqualToString:SGRestartNote]) continue;
        for (SGModRow *row in section.rows) if (!row.appliesAtOnce) row.needsRestart = YES;
        if ([section.footer isEqualToString:SGRestartNote]) section.footer = nil;
    }
}

@implementation SGModPage {
    SGModRow *_picking;   // the picture row a card was tapped on, while the rows that follow come in
    NSArray<SGModSection *> *_sections;
    BOOL _opened;
    NSArray<NSArray<SGModRow *> *> *_shown;   // each section's rows that show now (SGModRow.visible)
    UIView *_intro;
    UIView *_footer;
    NSTimer *_ticker;
    BOOL _live;
    BOOL _hasVisiblePredicates;
    SGModRow *_searchFocus;
    NSIndexPath *_nudgeAfterScroll;   // the switch a waiting row's tap is scrolling to
    SGLeadHeader *_header;
    UIView *_preview, *_cover;
    CAGradientLayer *_fade;
    BOOL _pinned;
    UIView *_ring;
    CGFloat _leadY;   // how far the lead has moved down the header to stay in sight
}

- (instancetype)initWithTitle:(NSString *)title intro:(NSString *)intro sections:(NSArray<SGModSection *> *)sections footer:(NSString *)footer {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(title);
    _sections = sections;
    BOOL marked = [intro isEqualToString:SGRestartNote];
    markRestartRows(sections, marked);
    _shown = [self rowsToShow];
    _intro = intro && !marked ? SGNote(intro) : nil;
    _footer = footer ? SGNote(footer) : nil;
    // Any row with a value, a test of when it shows, a number or a menu keeps a ticker running: a page row's
    // value can move while the page shows (a download's percentage beside the chevron), a row can come or go
    // by itself (a download that finished brings its Remove row), and a Reset row can move a slider.
    for (SGModSection *s in sections) for (SGModRow *row in s.rows) {
        _live |= row.value || row.visible || row.number || row.segments.count > 0;
        _hasVisiblePredicates |= (row.visible != nil);
    }
    return self;
}

- (NSArray<SGModSection *> *)settingsSections { return _sections; }

- (void)replaceSettingsSections:(NSArray<SGModSection *> *)sections { [self replaceSettingsSections:sections keeping:0]; }

- (void)replaceSettingsSections:(NSArray<SGModSection *> *)sections keeping:(NSUInteger)kept {
    UITableView *table = self.tableView;
    // Nothing is in use on a page that is not on screen yet.
    if (!kept || !self.viewIfLoaded.window) {
        [self takeSections:sections];
        [table reloadData];
    } else {
        // The new sections are taken inside the update: the table may first count the old ones there.
        [UIView performWithoutAnimation:^{
            [table performBatchUpdates:^{
                [table deleteSections:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(kept, self->_sections.count - kept)] withRowAnimation:UITableViewRowAnimationNone];
                [table insertSections:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(kept, sections.count - kept)] withRowAnimation:UITableViewRowAnimationNone];
                [self takeSections:sections];
            } completion:nil];
        }];
    }
    if (self.viewIfLoaded.window) [self startTicker];   // the settings back after a search may be the first rows that tick
}

- (void)takeSections:(NSArray<SGModSection *> *)sections {
    _sections = [sections copy];
    _shown = [self rowsToShow];
    _nudgeAfterScroll = nil;
    _live = NO;
    _hasVisiblePredicates = NO;
    for (SGModSection *s in _sections) for (SGModRow *row in s.rows) {
        _live |= row.value || row.visible || row.number || row.segments.count > 0;
        _hasVisiblePredicates |= (row.visible != nil);
    }
}

- (void)showSearchFocus {
    SGModRow *row = _searchFocus;
    _searchFocus = nil;
    if (!row) return;
    NSIndexPath *path = [self pathOfRow:row];
    if (!path) return;
    UITableView *table = self.tableView;
    [table layoutIfNeeded];
    [table scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    if (_pinned) {   // the middle of the room the preview leaves
        CGRect shown = UIEdgeInsetsInsetRect(table.bounds, self.rowInsets);
        CGFloat y = table.contentOffset.y + CGRectGetMidY([table rectForRowAtIndexPath:path]) - CGRectGetMidY(shown);
        table.contentOffset = CGPointMake(table.contentOffset.x, [self offsetWithin:y]);
    }
    [table layoutIfNeeded];
    UITableViewCell *cell = [table cellForRowAtIndexPath:path];
    if (!cell) return;
    // Do not invoke didSelectRow or change a setting. A transient overlay points out the actual row.
    UIView *mark = [[UIView alloc] initWithFrame:cell.bounds];
    mark.backgroundColor = [SGAccentMark() colorWithAlphaComponent:0.14];
    mark.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mark.userInteractionEnabled = NO;
    [cell addSubview:mark];   // over the value and the chevron too
    [UIView animateWithDuration:0.30 delay:0.55 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        mark.alpha = 0;
    } completion:^(BOOL finished) { [mark removeFromSuperview]; }];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, cell);
}

- (void)revealSettingRow:(SGModRow *)row {
    _searchFocus = row;
    if (self.isViewLoaded && self.view.window && self.navigationController.topViewController == self) {
        [self showSearchFocus];
    }
}

- (NSArray<NSArray<SGModRow *> *> *)rowsToShow {
    NSMutableArray<NSArray<SGModRow *> *> *shown = [NSMutableArray arrayWithCapacity:_sections.count];
    for (SGModSection *s in _sections) {
        NSMutableArray<SGModRow *> *rows = [NSMutableArray arrayWithCapacity:s.rows.count];
        for (SGModRow *row in s.rows) if (!row.visible || row.visible()) [rows addObject:row];
        [shown addObject:rows];
    }
    return shown;
}

// The rows that are to show now fade in where they sit and the others fade out, and whatever came in is
// scrolled toward, by half a screen at most: it opens under the switch that brought it, which may be the page's
// last row, and a long run of rows does not carry the page far from that switch. A section whose rows all go takes its heading and note with it, and
// they come back with its first row, so the whole section is faded rather than its rows. Answers whether
// anything moved; `done` runs once it has, and only then.
- (BOOL)showRowsThen:(void (^)(void))done {
    return [self showRows:YES waiting:nil then:done];
}

// The same, scrolling only when `scroll`: rows that come by themselves do not move the page under the eye. The rows of
// `waiting` that stay fade to their new state in the same update.
- (BOOL)showRows:(BOOL)scroll waiting:(NSArray<NSIndexPath *> *)waiting then:(void (^)(void))done {
    NSArray<NSArray<SGModRow *> *> *next = [self rowsToShow];
    if ([next isEqualToArray:_shown]) return NO;
    NSMutableArray<NSIndexPath *> *gone = [NSMutableArray array], *coming = [NSMutableArray array];
    NSMutableIndexSet *flipped = [NSMutableIndexSet indexSet];
    [_sections enumerateObjectsUsingBlock:^(SGModSection *s, NSUInteger section, BOOL *stop) {
        NSArray<SGModRow *> *before = self->_shown[section], *after = next[section];
        if ((before.count == 0) != (after.count == 0)) {
            [flipped addIndex:section];
            for (NSUInteger i = 0; i < after.count; i++) [coming addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:(NSInteger)section]];
            return;
        }
        [before enumerateObjectsUsingBlock:^(SGModRow *row, NSUInteger i, BOOL *stop) {
            if (![after containsObject:row]) [gone addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:(NSInteger)section]];
        }];
        [after enumerateObjectsUsingBlock:^(SGModRow *row, NSUInteger i, BOOL *stop) {
            if (![before containsObject:row]) [coming addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:(NSInteger)section]];
        }];
    }];
    NSPredicate *notFlipped = [NSPredicate predicateWithBlock:^BOOL(NSIndexPath *path, NSDictionary *bindings) {
        return ![flipped containsIndex:(NSUInteger)path.section];
    }];
    UITableView *table = self.tableView;
    [table performBatchUpdates:^{
        self->_shown = next;
        // A section is reloaded whole, or its rows moved, never both in one batch.
        [table reloadSections:flipped withRowAnimation:UITableViewRowAnimationFade];
        NSPredicate *stays = [NSPredicate predicateWithBlock:^BOOL(NSIndexPath *path, NSDictionary *bindings) { return ![gone containsObject:path]; }];
        [table reloadRowsAtIndexPaths:[[waiting ?: @[] filteredArrayUsingPredicate:stays] filteredArrayUsingPredicate:notFlipped] withRowAnimation:UITableViewRowAnimationFade];
        [table deleteRowsAtIndexPaths:[gone filteredArrayUsingPredicate:notFlipped] withRowAnimation:UITableViewRowAnimationFade];
        [table insertRowsAtIndexPaths:[coming filteredArrayUsingPredicate:notFlipped] withRowAnimation:UITableViewRowAnimationFade];
    } completion:^(BOOL finished) {
        if (scroll && coming.count) {
            CGRect rows = CGRectNull;
            for (NSIndexPath *path in coming) rows = CGRectUnion(rows, [table rectForRowAtIndexPath:path]);
            [self scrollToward:rows];
        }
        self->_picking = nil;
        if (done) done();
    }];
    return YES;
}

// What covers the table: the bars, and the preview with its fade while it is pinned.
- (UIEdgeInsets)rowInsets {
    UIEdgeInsets inset = self.tableView.adjustedContentInset;
    if (_pinned) inset.top += _header.lead.bounds.size.height + kLeadFade;
    return inset;
}

// The nearest offset to `y` the content reaches.
- (CGFloat)offsetWithin:(CGFloat)y {
    UITableView *table = self.tableView;
    UIEdgeInsets inset = table.adjustedContentInset;
    CGFloat most = MAX(-inset.top, table.contentSize.height + inset.bottom - table.bounds.size.height);
    return MAX(-inset.top, MIN(y, most));
}

// By as much as brings `rows` into view, but half the room at most either way, and never past the content or past the
// picture row whose pick they came with: the next pick is on it.
- (void)scrollToward:(CGRect)rows {
    UIEdgeInsets inset = self.rowInsets;
    CGFloat limit = (self.tableView.bounds.size.height - inset.top - inset.bottom) / 2;
    NSIndexPath *picking = _picking ? [self pathOfRow:_picking] : nil;
    if (picking) {
        CGFloat above = CGRectGetMinY([self.tableView rectForRowAtIndexPath:picking]) - (self.tableView.contentOffset.y + inset.top);
        limit = MAX(0, MIN(limit, above));
    }
    [self bring:rows within:limit];
}

// Answers whether the table scrolls.
- (BOOL)bring:(CGRect)rows within:(CGFloat)limit {
    UITableView *table = self.tableView;
    UIEdgeInsets inset = self.rowInsets;
    CGFloat room = table.bounds.size.height - inset.top - inset.bottom;
    CGFloat top = table.contentOffset.y + inset.top, bottom = top + room, move = 0;
    if (CGRectGetMaxY(rows) > bottom) move = MIN(CGRectGetMaxY(rows) - bottom, CGRectGetMinY(rows) - top);
    else if (CGRectGetMinY(rows) < top) move = CGRectGetMinY(rows) - top;
    CGFloat y = [self offsetWithin:table.contentOffset.y + MAX(-limit, MIN(move, limit))];
    if (fabs(y - table.contentOffset.y) < 1) return NO;
    [table setContentOffset:CGPointMake(table.contentOffset.x, y) animated:YES];
    return YES;
}

- (void)refreshVisibility {
    [self showRowsThen:nil];
}

- (void)showRowsPickedOn:(SGModRow *)row {
    _picking = row;
    if (![self showRowsThen:nil]) _picking = nil;
}

static SGModRow *switchForRow(SGModRow *row, NSArray<SGModSection *> *sections) {
    if (!row.waitsOn) return nil;
    for (SGModSection *section in sections) for (SGModRow *candidate in section.rows) {
        if (candidate != row && [candidate.key isEqualToString:row.waitsOn]) return candidate;
    }
    return nil;
}

- (SGModRow *)switchFor:(SGModRow *)row {
    return switchForRow(row, _sections);
}

// Follow chained switches, with a depth limit for cycles.
BOOL SGModRowIsWaiting(SGModRow *row, NSArray<SGModSection *> *sections) {
    if (row.lacks && row.lacks()) return YES;
    SGModRow *at = row;
    for (int step = 0; step < 4 && at.waitsOn; step++) {
        SGModRow *on = switchForRow(at, sections);
        if (!SGFlag(at.waitsOn, on.defaultOn)) return YES;
        at = on;
    }
    return NO;
}

- (BOOL)isWaiting:(SGModRow *)row {
    return SGModRowIsWaiting(row, _sections);
}

// Whether `row` waits on `key`, directly or through a switch it waits on.
- (BOOL)row:(SGModRow *)row waitsOnKey:(NSString *)key {
    SGModRow *at = row;
    for (int step = 0; step < 4 && at.waitsOn; step++) {
        if ([at.waitsOn isEqualToString:key]) return YES;
        at = [self switchFor:at];
    }
    return NO;
}

- (NSIndexPath *)pathOfRow:(SGModRow *)row {
    for (NSUInteger section = 0; section < _shown.count; section++) {
        NSUInteger index = [_shown[section] indexOfObjectIdenticalTo:row];
        if (index != NSNotFound) return [NSIndexPath indexPathForRow:(NSInteger)index inSection:(NSInteger)section];
    }
    return nil;
}

// A tap on a row waiting on a switch: the switch is brought into view if it is not, then nudged.
- (void)nudgeSwitchFor:(SGModRow *)row {
    NSIndexPath *path = [self pathOfRow:[self switchFor:row]];
    if (!path) return;
    UITableView *table = self.tableView;
    if ([self bring:[table rectForRowAtIndexPath:path] within:CGFLOAT_MAX]) _nudgeAfterScroll = path;
    else [self nudgeAt:path];
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    NSIndexPath *path = _nudgeAfterScroll;
    _nudgeAfterScroll = nil;
    if (path) [self nudgeAt:path];
}

// The switch leans 6pt toward on and settles back, with a light tap, so the eye and the finger find what to
// turn on first. Each nudge starts from wherever the last one has the switch, so taps in a row never jump it.
// With Reduce Motion nothing moves: the switch's row lights up for a moment instead.
- (void)nudgeAt:(NSIndexPath *)path {
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:path];
    UIView *toggle = controlsIn(cell).lastObject;
    if (!toggle) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, toggle);
    if (UIAccessibilityIsReduceMotionEnabled()) {
        UIColor *card = cell.backgroundColor;
        cell.backgroundColor = UIColor.systemGray4Color;
        [UIView animateWithDuration:0.4 delay:0.1 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            cell.backgroundColor = card;
        } completion:nil];
        return;
    }
    BOOL rtl = [UIView userInterfaceLayoutDirectionForSemanticContentAttribute:toggle.semanticContentAttribute] == UIUserInterfaceLayoutDirectionRightToLeft;
    UIViewPropertyAnimator *lean = [[UIViewPropertyAnimator alloc] initWithDuration:0.12 controlPoint1:CGPointMake(0.23, 1) controlPoint2:CGPointMake(0.32, 1) animations:^{
        toggle.transform = CGAffineTransformMakeTranslation(rtl ? -6 : 6, 0);
    }];
    [lean addCompletion:^(UIViewAnimatingPosition position) {
        UIViewPropertyAnimator *back = [[UIViewPropertyAnimator alloc] initWithDuration:0.4 dampingRatio:0.6 animations:^{
            toggle.transform = CGAffineTransformIdentity;
        }];
        [back startAnimation];
    }];
    [lean startAnimation];
}

// The row a switch or an ⓘ belongs to, by the cell it sits in: rows coming and going move the rows under
// them, so a position remembered when the cell was made may be stale.
- (NSIndexPath *)pathOf:(UIView *)control {
    UIView *view = control;
    while (view && ![view isKindOfClass:UITableViewCell.class]) view = view.superview;
    return view ? [self.tableView indexPathForCell:(UITableViewCell *)view] : nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.tableHeaderView = _intro;
    self.tableView.tableFooterView = _footer;
}

- (void)leadWithPreview:(UIView *)preview below:(NSArray<UIView *> *)below {
    _preview = preview;
    _header = [SGLeadHeader new];
    for (UIView *view in below) [_header addSubview:view];
    _header.lead = [UIView new];
    [_header addSubview:_header.lead];
    // Behind the preview, and on up over what the bar leaves clear.
    _cover = [UIView new];
    _cover.backgroundColor = SGPageBackground();
    [_header.lead addSubview:_cover];
    _fade = [CAGradientLayer layer];
    _fade.colors = @[(id)SGPageBackground().CGColor, (id)[SGPageBackground() colorWithAlphaComponent:0].CGColor];
    _fade.opacity = 0;
    _fade.actions = @{@"position": NSNull.null, @"bounds": NSNull.null, @"opacity": NSNull.null};
    [_header.lead.layer addSublayer:_fade];
    [_header.lead addSubview:preview];
    self.tableView.tableHeaderView = _header;
}

- (CGFloat)layOutHeaderForWidth:(CGFloat)width {
    // The preview adds the safe area to its margins itself.
    UIEdgeInsets margins = self.tableView.layoutMargins, sides = SGPageColumnSides(self.tableView);
    _preview.layoutMargins = UIEdgeInsetsMake(0, margins.left - sides.left, 0, margins.right - sides.right);
    CGFloat height = [_preview sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
    _preview.frame = CGRectMake(0, 0, width, height);
    return height;
}

// The header keeps the height it is given, so it is sized here and handed back to the table only when that changes: a
// table header set on every pass lays the table out again forever.
- (void)fitHeader {
    UITableView *table = self.tableView;
    CGFloat width = table.bounds.size.width;
    if (width <= table.layoutMargins.left + table.layoutMargins.right) return;
    CGSize size = CGSizeMake(width, [self layOutHeaderForWidth:width]);
    CGSize lead = CGSizeMake(width, CGRectGetMaxY(_preview.frame));
    if (!CGSizeEqualToSize(_header.lead.bounds.size, lead)) {
        _header.lead.frame = CGRectMake(0, _leadY, lead.width, lead.height);
        _cover.frame = CGRectMake(0, -table.bounds.size.height, lead.width, table.bounds.size.height + lead.height);
        _fade.frame = CGRectMake(0, lead.height, lead.width, kLeadFade);
    }
    if (CGSizeEqualToSize(_header.bounds.size, size)) return;
    _header.frame = (CGRect){CGPointZero, size};
    table.tableHeaderView = _header;
}

- (void)ringInPreview:(UIView *(^)(void))part {
    [_ring removeFromSuperview];
    UIView *ring = _ring = [UIView new];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGModPage *page = weakSelf;
        if (!page || page->_ring != ring) return;
        UIView *lead = page->_header.lead, *view = part();
        if (!view.window || ![view isDescendantOfView:lead]) return;
        ring.frame = CGRectInset([lead convertRect:view.bounds fromView:view], -5, -5);
        ring.userInteractionEnabled = NO;
        ring.layer.borderWidth = 2;
        ring.layer.borderColor = SGAccentMark().CGColor;
        ring.layer.cornerRadius = MIN(MAX(view.layer.cornerRadius, 3) + 5, ring.bounds.size.height / 2);
        ring.layer.cornerCurve = kCACornerCurveContinuous;
        ring.alpha = 0;
        [lead addSubview:ring];
        [UIView animateWithDuration:0.15 animations:^{ ring.alpha = 1; } completion:^(BOOL shown) {
            [UIView animateWithDuration:0.15 delay:0.6 options:UIViewAnimationOptionCurveEaseOut animations:^{ ring.alpha = 0; }
                             completion:^(BOOL gone) { [ring removeFromSuperview]; }];
        }];
    });
}

- (BOOL)previewStays {
    if (UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning()) return NO;
    // The restart bar's room counts as the rows', so its coming and going never lets the preview go.
    UITableView *table = self.tableView;
    CGFloat room = table.bounds.size.height - table.adjustedContentInset.top - table.adjustedContentInset.bottom + SGRestartBarRoom(table);
    return _header.lead.bounds.size.height <= room * kLeadMost;
}

// Runs on every layout pass, so on every frame the table scrolls: moves the lead down the header by as much as the
// header has gone up.
- (void)placeLead {
    UITableView *table = self.tableView;
    CGFloat y = _pinned ? MAX(0, table.contentOffset.y + table.adjustedContentInset.top) : 0;
    if (y != _leadY) {
        _leadY = y;
        CGRect frame = _header.lead.frame;
        frame.origin.y = y;
        _header.lead.frame = frame;
        _fade.opacity = (float)MIN(1, y / kLeadFade);
    }
    if (y == 0) return;
    // The table adds the rows and their headers wherever it likes among its views; the pinned Back and the scroll
    // indicators stay over the header.
    for (UIView *view in table.subviews.reverseObjectEnumerator) {
        if (view == _header) return;
        if (![view isKindOfClass:UITableViewCell.class] && view.class != UIView.class) continue;
        [table bringSubviewToFront:_header];
        SGPlacePageBar(self);
        return;
    }
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (_intro) SGFitNote(self.tableView, _intro, 24, 0);
    if (_footer) SGFitNote(self.tableView, _footer, 8, 24);
    if (_header) [self fitHeader];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateSettingsInsets];
    if (!_header) return;
    _pinned = [self previewStays];
    UITableView *table = self.tableView;
    UIEdgeInsets indicator = table.verticalScrollIndicatorInsets;
    CGFloat top = _pinned ? _header.lead.bounds.size.height : 0;
    if (indicator.top != top) {
        indicator.top = top;
        table.verticalScrollIndicatorInsets = indicator;
    }
    // The system's blur under the bar would take the top of the pinned preview with it.
    if (@available(iOS 26.0, *)) {
        if (table.topEdgeEffect.hidden != _pinned) table.topEdgeEffect.hidden = _pinned;
    }
    [self placeLead];
}

- (void)updateSettingsInsets { SGInsetForBars(self.tableView); }

- (void)viewWillAppear:(BOOL)animated {
    NSIndexPath *left = self.tableView.indexPathForSelectedRow;
    [super viewWillAppear:animated];
    // Reloaded whether or not anything ticks: a choice row is showing whatever was picked on the
    // page it opened, which is gone by the time this one comes back, and may bring rows or take them.
    _shown = [self rowsToShow];
    // Not on the way back from a page of its own.
    if (!_opened) for (NSArray<SGModRow *> *rows in _shown) for (SGModRow *row in rows) if (row.glows) [SGGlowRing turnOnce];
    _opened = YES;
    [self.tableView reloadData];
    // The row the page left through stays lit under the slide back and fades with it.
    if (left && left.section < self.tableView.numberOfSections && left.row < [self.tableView numberOfRowsInSection:left.section]) {
        [self.tableView selectRowAtIndexPath:left animated:NO scrollPosition:UITableViewScrollPositionNone];
        void (^fade)(id) = ^(id context) { [self.tableView deselectRowAtIndexPath:left animated:YES]; };
        if (![self.transitionCoordinator animateAlongsideTransition:fade completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            if (context.isCancelled) [self.tableView selectRowAtIndexPath:left animated:NO scrollPosition:UITableViewScrollPositionNone];
        }]) fade(nil);
    }
    [self startTicker];
}

- (void)startTicker {
    // A canceled back swipe appears the page again without it ever disappearing, so the old timer goes first.
    [_ticker invalidate];
    _ticker = nil;
    if (!_live) return;
    // The counters climb while the page is open; the labels are written straight into the cells so
    // that a reload never lands under a switch being dragged.
    _ticker = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    _ticker.tolerance = 0.1;
}

// Each second: the rows that come and go by themselves, then every value, slider and menu in view.
- (void)tick {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (_hasVisiblePredicates) [self showRows:NO waiting:nil then:nil];
    [self readValues];
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        if (!path) continue;
        SGModRow *row = [self rowAt:path];
        if ([cell isKindOfClass:SGModSliderCell.class]) [(SGModSliderCell *)cell readNumber];
        UIButton *menu = (UIButton *)endOf(cell);
        if (row.menu && [menu isKindOfClass:UIButton.class] && ![menu.accessibilityValue isEqualToString:SGL(row.value())] && !menu.isTracking) {
            [self setEnd:[self menuButtonFor:row] of:cell row:row];
        }
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self showSearchFocus];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_ticker invalidate];
    _ticker = nil;
}

- (void)readValues {
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        if (![self.tableView indexPathForCell:cell]) continue;   // a row fading out
        if ([cell isKindOfClass:SGModSegmentCell.class] || [cell isKindOfClass:SGPictureCell.class]) {
            [(id)cell readSegment];
            continue;
        }
        SGModRow *row = [self rowAt:[self.tableView indexPathForCell:cell]];
        NSNumber *laid = objc_getAssociatedObject(cell, &kUnderKey);
        if (laid && row.value && !row.number && laid.boolValue != valueGoesUnder(row)) {
            [self.tableView reloadRowsAtIndexPaths:@[[self.tableView indexPathForCell:cell]] withRowAnimation:UITableViewRowAnimationNone];
            continue;
        }
        if (row.value && !row.number && valueGoesUnder(row)
            && [cell.contentConfiguration isKindOfClass:UIListContentConfiguration.class]) {
            UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
            NSString *value = stackedValue(row);
            if ([value isEqualToString:content.secondaryText]) continue;
            content.secondaryText = value;
            cell.contentConfiguration = content;
            if (row.isNew && row.isNew()) cell.accessibilityValue = shownValue(row);
            continue;
        }
        if (opensWithValue(row)) {
            // valueAndChevron is sized to its text, so a new text gets a new one.
            NSString *text = shownValue(row) ?: @"";
            UILabel *shown = (UILabel *)endOf(cell).subviews.firstObject;
            if (![shown isKindOfClass:UILabel.class] || [shown.text ?: @"" isEqualToString:text]) continue;
            // Drawn whole when it wears "New": the capsule may not fit beside the new text.
            if (row.isNew && row.isNew()) [self.tableView reloadRowsAtIndexPaths:@[[self.tableView indexPathForCell:cell]] withRowAnimation:UITableViewRowAnimationNone];
            else [self setEnd:SGValueAndChevron(text) of:cell row:row];
            continue;
        }
        if (row.swatch) {
            UILabel *shown = (UILabel *)endOf(cell).subviews.lastObject;
            if ([shown isKindOfClass:UILabel.class] && ![shown.text isEqualToString:shownValue(row)]) [self setEnd:valueView(row) of:cell row:row];
            continue;
        }
        UILabel *label = (UILabel *)endOf(cell);
        if (!row.value || row.page || ![label isKindOfClass:UILabel.class] || [label.text isEqualToString:shownValue(row)]) continue;
        [self setEnd:valueView(row) of:cell row:row];
    }
}

// What a row ends in, behind its ⓘ when it has one, as bright as the row is.
- (void)setEnd:(UIView *)end of:(UITableViewCell *)cell row:(SGModRow *)row {
    cell.accessoryView = hasInfo(row) ? [self infoButtonBeside:end] : end;
    SGSetEndAlpha(cell, cell.contentView.alpha);
    [cell setNeedsLayout];
}

// Nil past a section's rows: a subclass draws sections of its own over empty ones here (the Tab bar pages).
- (SGModRow *)rowAt:(NSIndexPath *)path {
    NSArray<SGModRow *> *rows = _shown[(NSUInteger)path.section];
    return (NSUInteger)path.row < rows.count ? rows[(NSUInteger)path.row] : nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_shown[(NSUInteger)section].count;
}

// A slider row is laid out by hand; every other row sizes itself.
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
    SGModRow *row = [self rowAt:path];
    CGFloat width = table.bounds.size.width - table.layoutMargins.left - table.layoutMargins.right;
    if (row.number) return [SGModSliderCell heightFor:row width:width];
    if (row.picture) return [SGPictureCell heightFor:row width:width];
    if (row.segments.count) return [SGModSegmentCell heightFor:row width:width];
    return UITableViewAutomaticDimension;
}

// A section with no row showing has no heading, note or gap: they would sit over no card.
- (BOOL)isEmpty:(NSInteger)section {
    return _shown[(NSUInteger)section].count == 0;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    NSString *title = _sections[(NSUInteger)section].title;
    return title && ![self isEmpty:section] ? SGSectionHeader(table, title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    if ([self isEmpty:section]) return CGFLOAT_MIN;
    return _sections[(NSUInteger)section].title ? SGSectionHeaderHeight() : SGSectionGap;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    NSString *footer = SGL(_sections[(NSUInteger)section].footer);
    return footer && ![self isEmpty:section] ? SGSectionFooter(table, footer) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    NSString *footer = SGL(_sections[(NSUInteger)section].footer);
    return footer && ![self isEmpty:section] ? SGSectionFooterHeight(table, footer) : CGFLOAT_MIN;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    SGModRow *row = [self rowAt:path];
    if (row.cell) {
        UITableViewCell *cell = row.cell(table);
        if (row.dimsWithout) cell.contentView.alpha = [self isDimmed:row] ? SGWaitingAlpha : 1;
        return cell;
    }
    if (row.number) {
        SGModSliderCell *cell = [table dequeueReusableCellWithIdentifier:@"slider"] ?: [[SGModSliderCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"slider"];
        cell.backgroundColor = SGCardBackground();
        [cell showRow:row];
        showWaiting(cell, [self isWaiting:row], [self switchFor:row].title);
        return cell;
    }
    if (row.picture) {
        SGPictureCell *cell = [table dequeueReusableCellWithIdentifier:@"picture"] ?: [[SGPictureCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"picture"];
        cell.backgroundColor = SGCardBackground();
        BOOL waiting = [self isWaiting:row];
        [cell showRow:row waiting:waiting];
        showWaiting(cell, waiting, [self switchFor:row].title);
        __weak typeof(self) weakSelf = self;
        cell.picked = ^{
            [weakSelf readValues];   // another row's pictures may follow this one
            [weakSelf showRowsPickedOn:row];
        };
        return cell;
    }
    if (row.segments.count) {
        SGModSegmentCell *cell = [table dequeueReusableCellWithIdentifier:@"segment"] ?: [[SGModSegmentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"segment"];
        cell.backgroundColor = SGCardBackground();
        [cell showRow:row];
        showWaiting(cell, [self isWaiting:row], [self switchFor:row].title);
        return cell;
    }
    // A checked row's cells set their own accessory and traits, which no other row resets, and a row to tap is a button.
    BOOL button = !row.key && !row.checked && !row.menu && (row.page || row.action);
    UITableViewCell *cell = SGDequeueCell(table, row.checked ? @"checked" : button ? @"button" : @"row");
    SGFillCell(cell, SGL(row.title), shownSubtitle(row), titleColor(row), row.symbol);
    BOOL isNew = row.page && row.isNew && row.isNew();
    // A reused cell keeps its label, so every row sets it.
    cell.accessibilityLabel = !isNew ? nil : [NSString stringWithFormat:SGL(@"%@, new"), row.subtitle.length ? [NSString stringWithFormat:@"%@, %@", SGL(row.title), shownSubtitle(row)] : SGL(row.title)];
    // That label stands in for the row's own text, its value among it.
    cell.accessibilityValue = isNew && row.value ? shownValue(row) : nil;
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    BOOL under = valueGoesUnder(row);
    objc_setAssociatedObject(cell, &kUnderKey, @(under), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (under) content.secondaryText = stackedValue(row);
    if (row.color) content.secondaryTextProperties.color = row.color;
    BOOL tile = row.symbol && !row.color && self.tiles;
    if (tile) content.image = row.tint ? SGTileImageTinted(row.symbol, row.tint) : SGTileImage(row.symbol);
    else if (row.showsSymbol) {
        content.image = [UIImage systemImageNamed:row.symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:kPartSymbol weight:UIImageSymbolWeightRegular]];
        content.imageProperties.tintColor = [UIColor colorWithWhite:1 alpha:0.85];
        content.imageProperties.reservedLayoutSize = CGSizeMake(kPartSymbolBox, 0);
        content.imageToTextPadding = 12;
    } else if (!row.color) content.image = nil;
    CGFloat inset = tile ? SGTileRowInset : row.showsSymbol ? 16 + kPartSymbolBox + 12 : row.symbol && row.color ? 48 : 16;
    cell.contentConfiguration = content;
    SGSeparatorFrom(cell, inset);

    if (row.key) {
        BOOL locked = flagRowLocked(row);
        // A lock that beats an override shows over one; the others give way to it.
        BOOL beats = NO;
        if (locked) SGLockedFlagValue(row.key, &beats);
        BOOL showsLock = locked && (beats || !SGFlagOverride(row.key));
        BOOL stored = row.flag ? (showsLock ? lockedRowOn(row) : flagRowOn(row)) : SGFlag(row.key, row.defaultOn);
        BOOL on = stored != row.inverted;
        UIControl *toggle;
        if (row.glows) {
            SGGlowSwitch *glow = [SGGlowSwitch new];
            glow.on = on;
            glow.accessibilityLabel = SGL(row.title);
            toggle = glow;
        } else {
            UISwitch *plain = [UISwitch new];
            plain.onTintColor = SGAccentFill();
            plain.on = on;
            plain.accessibilityLabel = SGL(row.title);
            toggle = plain;
        }
        toggle.enabled = !locked;
        // A disabled switch would swallow the tap; letting it through is what gets the row asked.
        toggle.userInteractionEnabled = !locked;
        [toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        [self setEnd:toggle of:cell row:row];
        cell.selectionStyle = locked ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    } else if (row.page) {
        [self setEnd:row.value && !valueGoesUnder(row) ? SGValueAndChevron(shownValue(row)) : SGChevronView() of:cell row:row];
        NSAttributedString *marked = isNew ? titleWithCapsule(row, table, tile, cell.accessoryView) : nil;
        if (marked) {
            content.attributedText = marked;
            cell.contentConfiguration = content;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (row.menu) {
        [self setEnd:[self menuButtonFor:row] of:cell row:row];
    } else if (row.action && row.actionStyle == SGActionStyleEdit) {
        [self setEnd:row.value && !valueGoesUnder(row) ? SGValueAndChevron(shownValue(row)) : SGChevronView() of:cell row:row];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (row.value) {
        [self setEnd:valueGoesUnder(row) ? nil : valueView(row) of:cell row:row];
        cell.selectionStyle = row.action ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    } else if (row.action) {
        if (row.actionStyle == SGActionStyleLeave) [self setEnd:SGOutsideArrow() of:cell row:row];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    }
    // A list's checkmark.
    if (row.checked) SGCheckCell(cell, row.checked(), SGAccentMark());
    BOOL waiting = [self isWaiting:row];
    showWaiting(cell, waiting, [self switchFor:row].title);
    if (button) cell.accessibilityTraits = UIAccessibilityTraitButton | (waiting ? UIAccessibilityTraitNotEnabled : 0);
    if (waiting) cell.selectionStyle = UITableViewCellSelectionStyleNone;
    else if (flagRowLocked(row) || [self isDimmed:row]) showDim(cell, YES);
    return cell;
}

- (BOOL)isDimmed:(SGModRow *)row {
    if (!row.dimsWithout) return NO;
    for (SGModSection *section in _sections) for (SGModRow *on in section.rows) {
        if ([on.key isEqualToString:row.dimsWithout]) return !SGFlag(on.key, on.defaultOn);
    }
    return NO;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    SGModRow *row = [self rowAt:path];
    if ([self isWaiting:row]) {
        [table deselectRowAtIndexPath:path animated:NO];
        [self nudgeSwitchFor:row];
        return;
    }
    if (flagRowLocked(row)) {
        [table deselectRowAtIndexPath:path animated:YES];
        [self explainLock];
        return;
    }
    if (row.opened) row.opened();
    if (row.page) [self.navigationController pushViewController:row.page() animated:YES];
    if (!row.action) return;
    row.action();
    [table deselectRowAtIndexPath:path animated:YES];
    [self readValues];
}

// A menu row's value as a pop-up button, the way Settings draws one: the name in gray over the up and down
// chevrons, the menu opening on the first touch and anchored to the button, so it points at the row on iPad.
// A pick runs the row's block and every row is read again, the ones that follow from it with it.
- (UIButton *)menuButtonFor:(SGModRow *)row {
    NSString *current = row.value();
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIAction *> *items = [NSMutableArray array];
    [row.menu enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
        UIAction *item = [UIAction actionWithTitle:SGL(name) image:nil identifier:nil handler:^(UIAction *action) {
            NSString *key = row.menuKey;
            NSInteger fallback = row.menuFallback;
            if (key && row.needsRestart) SGRestartWillChange(key, ^id { return @(SGInt(key, fallback)); });
            if (key && row.willChange) row.willChange();
            if (key) SGSetInt(key, (NSInteger)i);
            if (row.chosen) row.chosen((NSInteger)i);
            void (^reload)(void) = ^{ [weakSelf.tableView reloadData]; };
            if (![weakSelf showRowsThen:reload]) reload();
        }];
        if (i < row.choiceNotes.count) item.subtitle = SGL(row.choiceNotes[i]);
        item.state = [name isEqualToString:current] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [items addObject:item];
    }];
    return SGMenuButton(SGL(row.title), SGL(current), hasInfo(row), items);
}

// The ⓘ to the left of the switch (or of a choice's name and chevron), the gray of a subtitle. Its touch target
// reaches up to the switch.
- (UIView *)infoButtonBeside:(UIView *)toggle {
    __weak typeof(self) weakSelf = self;
    __block __weak UIView *weakBox;
    UIView *box = SGWithInfo(toggle, ^{ [weakSelf infoTapped:weakBox.subviews.firstObject]; });
    weakBox = box;
    return box;
}

- (void)infoTapped:(UIButton *)button {
    NSIndexPath *path = [self pathOf:button];
    if (!path) return;
    SGModRow *row = [self rowAt:path];
    if (row.help) {
        row.help();
        return;
    }
    if (row.looks) {
        [self showLooksOf:row from:button];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(row.title) message:SGL(row.info) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

// A pick closes the popover and flips the row's own switch, so it is stored, counted and followed as a flip by hand is.
- (void)showLooksOf:(SGModRow *)row from:(UIButton *)button {
    __block NSInteger picked = [self switchOf:row].isOn;
    UIImage *(^looks)(BOOL, CGSize) = row.looks;
    SGModRow *pictures = SGPictureRow(nil, @[@"Off", @"On"], ^NSInteger { return picked; }, ^(NSInteger index) { picked = index; },
                                      ^UIImage *(NSInteger index, CGSize size) { return looks(index == 1, size); });
    SGPictureCell *cell = [[SGPictureCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = UIColor.clearColor;
    [cell showRow:pictures waiting:NO];
    cell.accessibilityHint = SGL(row.title);   // seen, the arrow says which row this is
    UIViewController *panel = [UIViewController new];
    CGFloat width = [SGPictureCell widthFor:pictures];
    panel.preferredContentSize = CGSizeMake(width, [SGPictureCell heightFor:pictures width:width]);
    cell.translatesAutoresizingMaskIntoConstraints = NO;
    [panel.view addSubview:cell];
    UILayoutGuide *room = panel.view.safeAreaLayoutGuide;   // leaves out the arrow
    [NSLayoutConstraint activateConstraints:@[
        [cell.topAnchor constraintEqualToAnchor:room.topAnchor], [cell.bottomAnchor constraintEqualToAnchor:room.bottomAnchor],
        [cell.leadingAnchor constraintEqualToAnchor:room.leadingAnchor], [cell.trailingAnchor constraintEqualToAnchor:room.trailingAnchor],
    ]];
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakPanel = panel;
    cell.picked = ^{
        weakPanel.view.userInteractionEnabled = NO;   // a second tap while it closes
        [weakPanel.presentingViewController dismissViewControllerAnimated:YES completion:^{
            UISwitch *toggle = [weakSelf switchOf:row];
            if (toggle.isOn == picked) return;
            [toggle setOn:picked animated:YES];
            [toggle sendActionsForControlEvents:UIControlEventValueChanged];
        }];
    };
    SGPresentPopover(panel, button);
}

// The switch of a row on screen.
- (UISwitch *)switchOf:(SGModRow *)row {
    NSIndexPath *path = [self pathOfRow:row];
    UITableViewCell *cell = path ? [self.tableView cellForRowAtIndexPath:path] : nil;
    return cell ? (UISwitch *)controlsIn(cell).lastObject : nil;
}

// Reloads the table once no slider on it is under a finger. A reload mid-drag gave the dragged slider's cell to another
// row, so the finger went on moving that row's slider instead (a Strength slider dragged just after the switch over it
// was turned on handed the drag to the Strength slider above it).
static BOOL sliderHeld(UIView *view) {
    if ([view isKindOfClass:UISlider.class] && ((UISlider *)view).isTracking) return YES;
    for (UIView *sub in view.subviews) if (sliderHeld(sub)) return YES;
    return NO;
}

// How long the glass switch takes from a tap to rest: the drop falls back 0.2 s after it sets off and settles over the
// next 0.6 s (Core/SGGlassThumb.m: kTapDropDelay, kDropDuration), with a little to spare. At 0.7 s the reload still
// cut the fall short now and then.
static const NSTimeInterval kGlassSwitchSettle = 0.95;

- (void)reloadWhenIdle {
    if (sliderHeld(self.tableView)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self reloadWhenIdle]; });
        return;
    }
    [self.tableView reloadData];
}

- (void)toggled:(UIControl *)toggle {
    BOOL on = [(UISwitch *)toggle isOn];
    NSIndexPath *path = [self pathOf:toggle];
    if (!path) return;
    SGModRow *row = [self rowAt:path];
    NSString *key = row.key;
    BOOL fallback = row.defaultOn;
    if (row.needsRestart && !row.flag) SGRestartWillChange(key, ^id { return @(SGFlag(key, fallback)); });
    if (row.willChange) row.willChange();
    if (row.flag) SGSetFlagOverride(row.key, on != row.inverted ? @(!row.forceOff) : nil);
    else SGSetEnabled(row.key, on != row.inverted);
    if (row.changed) row.changed(on);
    // A glowing switch is let finish its slide before the reload puts a new one in its place; rows coming
    // or going are let finish first too. So is iOS 26's switch below iOS 26 (SGGlassSwitch.x): its drop crosses the
    // track and falls back over about 0.7 s, and a reload at once put a fresh switch in its place mid-way, so all
    // that showed of a flip was the drop coming up and going.
    NSTimeInterval wait = [toggle isKindOfClass:SGGlowSwitch.class] ? 0.45 : SGUseLegacyGlass() ? kGlassSwitchSettle : 0;
    void (^reload)(void) = ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self reloadWhenIdle]; });
    };
    // The rows waiting on this switch stay where they are and fade to their new state. Looked up before rows go: until
    // the table has laid out, the paths it calls visible are the old ones, past the end of a section that got shorter.
    NSMutableArray<NSIndexPath *> *waiting = [NSMutableArray array];
    for (NSIndexPath *visible in self.tableView.indexPathsForVisibleRows) {
        SGModRow *other = [self rowAt:visible];
        if ([self row:other waitsOnKey:row.key] || (row.key && [other.dimsWithout isEqualToString:row.key])) [waiting addObject:visible];
    }
    if (![self showRows:YES waiting:waiting then:row.changed ? reload : nil]) {
        if (waiting.count) [self.tableView reloadRowsAtIndexPaths:waiting withRowAnimation:UITableViewRowAnimationFade];
        if (row.changed) reload();
    }
    if (on && row.warning) [self warn:row];
}

// A locked row will not move, and nothing on it says why.
- (void)explainLock {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:SGL(@"Overridden by another setting")
                         message:SGL(@"Another switch is forcing this flag, so the row shows what it forces instead of taking a value of its own.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)warn:(SGModRow *)row {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:SGL(@"%@ is unstable"), SGL(row.title)]
                                                                  message:SGL(row.warning)
                                                           preferredStyle:UIAlertControllerStyleAlert];
    if (SGRepoURL) [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Open GitHub") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        SGOpenURL(SGRepoURL);
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

@end
