// The Audio effects page. It is not an SGModPage: its sliders store as they move, its cards open out
// into their controls as their switches go on, and its status line and the effects' errors come and go
// while it is open, none of which a page of fixed rows does. It keeps Settings/'s look all the same: the
// cards, the 13pt titles over 11pt subtitles, the tiles, the value and the chevron, the checkmark lists.
#import <CoreText/SFNTLayoutTypes.h>
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "AudioEffectsPage.h"
#import "AudioEffectsPresets.h"
#import "SGDSPCurveView.h"

typedef NS_ENUM(NSInteger, SGDSPRowKind) {
    SGDSPRowSlider,   // a number, stored as the slider moves
    SGDSPRowChoice,   // one of a list of names, stored as its index
    SGDSPRowPage,     // a page of its own, its value beside the chevron
    SGDSPRowCurve,    // the equalizer's or the compressor's gains
};

@interface SGDSPRow : NSObject
@property (nonatomic) SGDSPRowKind kind;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *unit;
@property (nonatomic, copy) NSArray<NSString *> *names;   // a choice's, or what a slider's steps read as
@property (nonatomic) double scale;                        // what a slider's stored number is shown times
@property (nonatomic, copy) NSString *(^value)(void);
// A slider whose number is not a dsp key: -100 ... 100, read and stored through these, and shown by `text`.
// A choice with them reads and stores its index through them instead of the key.
@property (nonatomic, copy) double (^get)(void);
@property (nonatomic, copy) void (^set)(double);
@property (nonatomic, copy) NSString *(^text)(double);
@property (nonatomic, copy) UIViewController *(^page)(void);
@end

@implementation SGDSPRow
@end

// An effect's card: the switch at its head and the rows it opens out into while the switch is on.
@interface SGDSPEffect : NSObject
@property (nonatomic, copy) NSString *key;   // the switch; nil for output control, which has none
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSArray<SGDSPRow *> *rows;
@end

@implementation SGDSPEffect
@end

#pragma mark - the effects

static SGDSPRow *row(SGDSPRowKind kind, NSString *title, NSString *key) {
    SGDSPRow *row = [SGDSPRow new];
    row.kind = kind;
    row.title = title;
    row.key = key;
    row.scale = 1;
    return row;
}

static SGDSPRow *slider(NSString *title, NSString *key, NSString *unit) {
    SGDSPRow *r = row(SGDSPRowSlider, title, key);
    r.unit = unit;
    return r;
}

// The output playing now's balance, which each output keeps for itself (AudioEffectsPresets.h).
static SGDSPRow *balanceRow(void) {
    SGDSPRow *r = row(SGDSPRowSlider, @"Balance", nil);
    r.get = ^double { return (double)SGAutoEqBalance(); };
    r.set = ^(double percent) { SGAutoEqSetBalance((NSInteger)lround(percent)); };
    r.text = ^NSString *(double percent) {
        NSInteger p = (NSInteger)lround(percent);
        return p == 0 ? SGL(@"Center") : [NSString stringWithFormat:SGL(p < 0 ? @"L %ld" : @"R %ld"), (long)labs(p)];
    };
    return r;
}

static SGDSPRow *choice(NSString *title, NSString *key, NSArray<NSString *> *names) {
    SGDSPRow *r = row(SGDSPRowChoice, title, key);
    r.names = names;
    return r;
}

static NSInteger choiceIndex(SGDSPRow *row) {
    return (NSInteger)lround(row.get ? row.get() : SGDSPNumber(row.key));
}

// The preset that the output playing now loads when audio moves to it, or None: the built-in ones, then the
// user's. One of the user's with a built-in one's name is listed once, and is the one that loads. None is
// index 0 whatever the presets are named, so one of the user's called None is a preset like any other.
static SGDSPRow *presetRow(void) {
    NSMutableOrderedSet<NSString *> *presets = [NSMutableOrderedSet orderedSetWithArray:SGDSPBuiltInPresetNames()];
    [presets addObjectsFromArray:SGDSPUserPresetNames()];
    [presets removeObject:SGDSPBeforePresets];   // rewritten by the Presets page: not a preset to tie an output to
    NSArray<NSString *> *names = [@[@"None"] arrayByAddingObjectsFromArray:presets.array];
    SGDSPRow *r = choice(@"Preset for this output", nil, names);
    r.get = ^double {
        NSString *preset = SGAutoEqOutputPreset();
        NSUInteger index = preset ? [presets indexOfObject:preset] : NSNotFound;
        return index == NSNotFound ? 0 : (double)index + 1;
    };
    r.set = ^(double index) { SGAutoEqSetOutputPreset(index > 0 ? names[(NSUInteger)index] : nil); };
    return r;
}

static SGDSPRow *pageRow(NSString *title, NSString *(^value)(void), UIViewController *(^page)(void)) {
    SGDSPRow *r = row(SGDSPRowPage, title, nil);
    r.value = value;
    r.page = page;
    return r;
}

static SGDSPRow *fileRow(NSString *title, SGDSPFileKind kind) {
    return pageRow(title, ^NSString *{ return SGDSPChosenFile(kind); }, ^UIViewController *{ return SGDSPLibraryPage(kind); });
}

static SGDSPEffect *effect(NSString *key, NSString *title, NSString *subtitle, NSArray<SGDSPRow *> *rows) {
    SGDSPEffect *e = [SGDSPEffect new];
    e.key = key;
    e.title = title;
    e.subtitle = subtitle;
    e.rows = rows;
    return e;
}

// The response's points, or Flat when every gain is zero, the way the stored text reads before anything is pasted.
static NSString *graphicEqSummary(void) {
    NSString *text = SGDSPString(SGKeyDSPGraphicEqNodes);
    NSRange colon = [text rangeOfString:@":"];
    if (colon.location != NSNotFound) text = [text substringFromIndex:colon.location + 1];
    NSUInteger points = 0;
    BOOL flat = YES;
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSString *pair in [text componentsSeparatedByString:@";"]) {
        NSArray<NSString *> *parts = [[pair stringByTrimmingCharactersInSet:space] componentsSeparatedByCharactersInSet:space];
        parts = [parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if (parts.count != 2) continue;
        points++;
        flat &= parts[1].doubleValue == 0;
    }
    return flat ? SGL(@"Flat") : [NSString stringWithFormat:SGL(@"%lu points"), (unsigned long)points];
}

// Under the Effects switch. Off says nothing the switch does not.
static NSString *statusLine(void) {
    return SGDSPSwitch(SGKeyDSP) ? SGDSPStatus() : nil;
}

// Under Output control: when it works, and that two of its rows are the output's own.
static NSString *outputNote(void) {
    return SGL(@"Gain, balance and limiter, while Effects is on. The balance and the preset belong to the output playing now.");
}

// The effects' cards. The engine runs them in an order of its own (SGDSPEngine.m).
static NSArray<SGDSPEffect *> *effects(void) {
    // Stored as 0 to 100 around 50, shown as the side's level, 100% leaving it as it is.
    SGDSPRow *width = slider(@"Width", SGKeyDSPStereoWideLevel, @"%");
    width.scale = 2;
    return @[
        effect(nil, @"Output control", nil, @[
            slider(@"Post gain", SGKeyDSPPostGain, @" dB"),
            slider(@"Limiter threshold", SGKeyDSPLimiterThreshold, @" dB"),
            slider(@"Limiter release", SGKeyDSPLimiterRelease, @" ms"),
            balanceRow(),
            presetRow(),
        ]),
        effect(SGKeyDSPCompander, @"Multiband compander", @"Evens out or livens up the dynamics", @[
            row(SGDSPRowCurve, nil, SGKeyDSPCompanderGains),
            slider(@"Release", SGKeyDSPCompanderTime, @" s"),
        ]),
        effect(SGKeyDSPBass, @"Bass boost", @"Lifts the low end", @[
            slider(@"Maximum gain", SGKeyDSPBassGain, @" dB"),
        ]),
        effect(SGKeyDSPEqualizer, @"Equalizer", @"15 bands, with presets", @[
            row(SGDSPRowCurve, nil, SGKeyDSPEqualizerGains),
        ]),
        effect(SGKeyDSPGraphicEq, @"Graphic EQ", @"Any curve, like AutoEq's corrections", @[
            pageRow(@"Response", ^NSString *{ return graphicEqSummary(); }, ^UIViewController *{ return SGDSPGraphicEqPage(); }),
        ]),
        effect(SGKeyDSPConvolver, @"Convolver", @"Recorded rooms and speakers", @[
            fileRow(@"Impulse response", SGDSPFileImpulseResponse),
            choice(@"Optimization", SGKeyDSPConvolverMode, SGDSPConvolverModeNames()),
        ]),
        effect(SGKeyDSPDDC, @"ViPER DDC", @"Headphone correction files", @[
            fileRow(@"DDC file", SGDSPFileDDC),
        ]),
        effect(SGKeyDSPLiveprog, @"Liveprog", @"Effects written as EEL scripts", @[
            fileRow(@"Script", SGDSPFileLiveprog),
        ]),
        effect(SGKeyDSPReverb, @"Reverb", @"A room around the music", @[
            choice(@"Room", SGKeyDSPReverbPreset, SGDSPReverbPresetNames()),
            slider(@"Amount", SGKeyDSPReverbAmount, @"%"),
        ]),
        effect(SGKeyDSPStereoWide, @"Stereo widening", @"A wider or narrower stereo image", @[
            width,
        ]),
        effect(SGKeyDSPCrossfeed, @"Crossfeed", @"Softer stereo on headphones", @[
            choice(@"Preset", SGKeyDSPCrossfeedMode, SGDSPCrossfeedModeNames()),
        ]),
        effect(SGKeyDSPTube, @"Analog modeling", @"Tube amplifier warmth", @[
            slider(@"Drive", SGKeyDSPTubeDrive, @" dB"),
        ]),
        effect(SGKeyDSPAmbient, @"Ambient sound", @"Rain, waves or noise under the music", @[
            choice(@"Sound", SGKeyDSPAmbientSound, SGDSPAmbientSoundNames()),
            slider(@"Level", SGKeyDSPAmbientLevel, @"%"),
        ]),
    ];
}

// Read the effect descriptors only; searching must not open the DSP page or enable an effect.
NSArray<NSString *> *SGDSPSettingsSearchTerms(void) {
    NSMutableArray *terms = [NSMutableArray arrayWithArray:@[@"Presets", @"Headphones", @"AutoEq"]];
    for (SGDSPEffect *effect in effects()) {
        [terms addObject:effect.title];
        for (SGDSPRow *row in effect.rows) if (row.title.length) {
            [terms addObject:[NSString stringWithFormat:@"%@ — %@", effect.title, row.title]];
        }
    }
    return terms;
}

NSString *SGDSPSummary(void) {
    if (!SGDSPSwitch(SGKeyDSP)) return @"Off";
    NSUInteger on = 0;
    for (SGDSPEffect *e in effects()) on += e.key && SGDSPSwitch(e.key);
    if (!on) return @"On";
    return on == 1 ? @"1 effect" : [NSString stringWithFormat:SGL(@"%lu effects"), (unsigned long)on];
}

#pragma mark - numbers

// On the step's grid (every range starts on it), without the float noise of getting there.
// A row's range: its key's, or the balance's, whose number is not a dsp key.
static SGDSPRange rangeOf(SGDSPRow *row) {
    return row.set ? (SGDSPRange){-100, 100, 0, 1} : SGDSPRangeFor(row.key);
}

static double snapped(SGDSPRange range, double value) {
    if (range.step > 0) value = round(round(value / range.step) * range.step * 1e6) / 1e6;
    return MAX(range.min, MIN(range.max, value));
}

// "−3.5 dB", "+2 dB", "60 ms", "0.22 s", "60%": the step's decimals unless the number is whole, a sign
// where the range runs both ways, and a real minus.
static NSString *numberText(SGDSPRow *row, double value) {
    if (row.names.count) {
        NSInteger index = (NSInteger)lround(value);
        return SGL(row.names[(NSUInteger)MAX(0, MIN((NSInteger)row.names.count - 1, index))]);
    }
    if (row.text) return row.text(value);
    SGDSPRange range = SGDSPRangeFor(row.key);
    double step = range.step * row.scale;
    value *= row.scale;
    int decimals = step >= 1 ? 0 : step >= 0.1 ? 1 : 2;
    if (fabs(value - round(value)) < 1e-6) decimals = 0;
    NSString *number = [NSString stringWithFormat:@"%.*f", decimals, fabs(value)];
    NSString *sign = number.doubleValue == 0 ? @"" : value < 0 ? @"−" : range.min < 0 && range.max > 0 ? @"+" : @"";
    // The region's decimal sign, as in the other pages' numbers.
    number = [NSString localizedStringWithFormat:@"%.*f", decimals, fabs(value)];
    // Seconds are written out in some languages' own letters; the other units are the same symbols in all but Russian's.
    if ([row.unit isEqualToString:@" s"]) return [NSString stringWithFormat:SGL(@"%@ s"), [sign stringByAppendingString:number]];
    return [NSString stringWithFormat:@"%@%@%@", sign, number, row.unit ?: @""];
}

// Figures that do not shift sideways as they change, in whatever face the titles are in.
static UIFont *tabular(UIFont *font) {
    UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorByAddingAttributes:@{
        UIFontDescriptorFeatureSettingsAttribute: @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType),
                                                     UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}],
    }];
    return [UIFont fontWithDescriptor:descriptor size:font.pointSize];
}

#pragma mark - the slider row

// A step at a time for VoiceOver, or a twentieth of the range where the steps are too fine to swipe through.
@interface SGDSPSlider : UISlider
@property (nonatomic) float spokenStep;
@end

@implementation SGDSPSlider

- (void)accessibilityIncrement {
    self.value += self.spokenStep;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)accessibilityDecrement {
    self.value -= self.spokenStep;
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}

@end

// The title and the value over a slider in the accent color, storing each step as the thumb reaches it.
@interface SGDSPSliderCell : UITableViewCell
- (void)showRow:(SGDSPRow *)row;
// After -showRow:, dimmed and still while the page's Effects switch is off.
- (void)showWaiting:(BOOL)waiting;
@end

static const CGFloat kNeutralDot = 4;

// The value a number has until set, marked where the track runs on to both sides of it.
static BOOL marksNeutral(SGDSPRange range) {
    double part = (range.fallback - range.min) / (range.max - range.min);
    return part > 0.02 && part < 0.98;
}

@implementation SGDSPSliderCell {
    SGDSPRow *_row;
    UILabel *_title, *_value;
    SGDSPSlider *_slider;
    double _shown;
    UIView *_dot;    // under the value it has until set, as on every other slider
    BOOL _detents;   // few enough steps that the thumb jumps between them as it is dragged
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _title = [UILabel new];
    _title.textColor = UIColor.whiteColor;
    _title.isAccessibilityElement = NO;
    _value = [UILabel new];
    _value.textColor = SGGrey();
    _value.textAlignment = NSTextAlignmentRight;
    _value.isAccessibilityElement = NO;
    _slider = [SGDSPSlider new];
    _slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.16];
    [_slider addTarget:self action:@selector(moved) forControlEvents:UIControlEventValueChanged];
    [_slider addTarget:self action:@selector(released) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    _dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kNeutralDot, kNeutralDot)];
    _dot.backgroundColor = SGGrey();
    _dot.layer.cornerRadius = kNeutralDot / 2;
    for (UIView *view in @[_title, _value, _slider, _dot]) [self.contentView addSubview:view];
    SGSeparatorFrom(self, 16);
    return self;
}

- (void)showRow:(SGDSPRow *)row {
    _row = row;
    SGDSPRange range = rangeOf(row);
    NSInteger count = range.step > 0 ? (NSInteger)lround((range.max - range.min) / range.step) : 0;
    _detents = count > 0 && count <= 24;
    _dot.hidden = !marksNeutral(range);
    _title.font = SGTitleFont();
    _value.font = tabular(SGTitleFont());
    _title.text = SGL(row.title);
    _slider.minimumTrackTintColor = SGAccentFill();
    _slider.minimumValue = (float)range.min;
    _slider.maximumValue = (float)range.max;
    _slider.spokenStep = (float)(count > 0 && count <= 40 ? range.step : snapped(range, range.min + (range.max - range.min) / 20) - range.min);
    _shown = row.get ? row.get() : SGDSPNumber(row.key);
    _slider.value = (float)_shown;
    // The balance is kept per output, so with none known yet there is nowhere to keep it.
    _slider.enabled = !row.set || SGAutoEqOutputUID().length > 0;
    // The balance's left is the left ear, in every language.
    _slider.semanticContentAttribute = row.set ? UISemanticContentAttributeForceLeftToRight : UISemanticContentAttributeUnspecified;
    _slider.accessibilityLabel = _title.text;
    [self showValue];
}

- (void)showWaiting:(BOOL)waiting {
    self.contentView.alpha = waiting ? SGWaitingAlpha : 1;
    if (waiting) _slider.enabled = NO;
    _slider.accessibilityHint = waiting ? [NSString stringWithFormat:SGL(@"Turn on %@ first."), SGL(@"Effects")] : nil;
}

- (void)showValue {
    _value.text = numberText(_row, _shown);
    _slider.accessibilityValue = _value.text;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width, side = 16;
    CGFloat y = SGLayOutSliderText(_title, _value, nil, side, 12, width - 2 * side);
    _slider.frame = CGRectMake(side, y + 6, width - 2 * side, 28);
    if (_dot.hidden) return;
    CGRect bounds = _slider.bounds;
    CGRect thumb = [_slider thumbRectForBounds:bounds trackRect:[_slider trackRectForBounds:bounds] value:(float)rangeOf(_row).fallback];
    _dot.center = CGPointMake(side + CGRectGetMidX(thumb), CGRectGetMaxY(_slider.frame) + kNeutralDot / 2);
}

- (void)moved {
    double value = snapped(rangeOf(_row), _slider.value);
    // The balance catches on the middle, so Center is easy to find again.
    if (_row.set && fabs(value) <= 3) value = 0;
    if (_detents || (_row.set && value == 0)) _slider.value = (float)value;
    if (value == _shown) return;
    _shown = value;
    if (_row.set) _row.set(value);
    else SGDSPSetNumber(_row.key, value);
    [self showValue];
}

- (void)released {
    [_slider setValue:(float)_shown animated:YES];
}

@end

#pragma mark - the curve row

@interface SGDSPCurveCell : UITableViewCell
@property (nonatomic, strong) SGDSPCurveView *curve;
@end

@implementation SGDSPCurveCell
- (void)layoutSubviews {
    [super layoutSubviews];
    self.curve.frame = self.contentView.bounds;
}
@end

#pragma mark - the page

@interface SGDSPPage : SGPage
@end

@implementation SGDSPPage {
    NSArray<SGDSPEffect *> *_effects;
    NSMutableSet<NSString *> *_open;                          // the effects showing their rows
    NSMutableDictionary<NSString *, NSString *> *_errors;     // the errors showing, by switch key
    UIView *_credits;
    UITextView *_creditsText;
    NSTimer *_ticker;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = SGL(@"Audio effects");
    _effects = effects();
    _open = [NSMutableSet set];
    _errors = [NSMutableDictionary dictionary];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self buildCredits];
    self.tableView.tableFooterView = _credits;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(outputsChanged) name:SGAutoEqOutputsChangedNotification object:nil];
}

// Audio went to another output: its balance, its name and the preset it may have loaded replace the last
// one's, so the switches, open cards and values are read again.
- (void)outputsChanged {
    if (!self.isViewLoaded || !self.view.window) return;
    [self readState];
    [self.tableView reloadData];
}

// The libraries two of the effects run on, in the gray of a note with the names as links.
- (void)buildCredits {
    NSDictionary *grey = @{NSFontAttributeName: SGSubtitleFont(), NSForegroundColorAttributeName: SGGrey()};
    NSString *line = [NSString stringWithFormat:SGL(@"Crossfeed is %@ by Boris Mikhaylov. Liveprog runs on %@, from Cockos' WDL."), @"libbs2b", @"EEL2"];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:line attributes:grey];
    for (NSArray<NSString *> *link in @[@[@"libbs2b", @"https://github.com/alexmarsev/libbs2b"], @[@"EEL2", @"https://github.com/justinfrankel/WDL"]]) {
        NSRange range = [line rangeOfString:link[0]];
        if (range.location != NSNotFound) [text addAttribute:NSLinkAttributeName value:[NSURL URLWithString:link[1]] range:range];
    }
    _creditsText = [UITextView new];
    _creditsText.attributedText = text;
    _creditsText.editable = NO;
    _creditsText.scrollEnabled = NO;
    _creditsText.backgroundColor = UIColor.clearColor;
    _creditsText.textContainerInset = UIEdgeInsetsZero;
    _creditsText.textContainer.lineFragmentPadding = 0;
    _creditsText.linkTextAttributes = @{NSForegroundColorAttributeName: UIColor.whiteColor};
    _credits = [UIView new];
    [_credits addSubview:_creditsText];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    // SGFitNote's way, for a text view rather than a label.
    UITableView *table = self.tableView;
    CGFloat inset = table.layoutMargins.left + 16, width = table.bounds.size.width - inset - table.layoutMargins.right - 16;
    CGFloat height = ceil([_creditsText sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    _creditsText.frame = CGRectMake(inset, 8, width, height);
    CGSize size = CGSizeMake(table.bounds.size.width, 8 + height + 24);
    if (CGSizeEqualToSize(_credits.bounds.size, size)) return;
    _credits.frame = (CGRect){_credits.frame.origin, size};
    table.tableFooterView = _credits;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // A choice, a file or the GraphicEQ text may have changed on the page this one opened, and the presets
    // on the Presets page.
    _effects = effects();
    [self readState];
    [self.tableView reloadData];
    // A canceled back swipe appears the page again without it ever disappearing, so the old timer goes first.
    [_ticker invalidate];
    _ticker = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    _ticker.tolerance = 0.1;
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_ticker invalidate];
    _ticker = nil;
}

- (void)readState {
    [_open removeAllObjects];
    [_errors removeAllObjects];
    for (SGDSPEffect *e in _effects) {
        if (!e.key || SGDSPSwitch(e.key)) [_open addObject:e.key ?: @""];
        if (e.key && SGDSPSwitch(e.key)) _errors[e.key] = SGDSPError(e.key);
    }
}

#pragma mark - rows

// Section 0 is the effects' switch, Presets and Headphones, then a card per effect, then the reset.
- (SGDSPEffect *)effectIn:(NSInteger)section {
    return section >= 1 && section <= (NSInteger)_effects.count ? _effects[(NSUInteger)section - 1] : nil;
}

- (BOOL)isOpen:(SGDSPEffect *)e {
    return [_open containsObject:e.key ?: @""];
}

// An effect's switch is its card's first row. Output control has none, so its name is the card's header.
static NSInteger headRows(SGDSPEffect *e) { return e.key ? 1 : 0; }

- (NSInteger)rowCountOf:(SGDSPEffect *)e {
    if (![self isOpen:e]) return 1;
    return headRows(e) + (NSInteger)e.rows.count + (e.key && _errors[e.key] ? 1 : 0);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
    return (NSInteger)_effects.count + 2;
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    SGDSPEffect *e = [self effectIn:section];
    return e ? [self rowCountOf:e] : section == 0 ? 3 : 1;
}

- (BOOL)isOutput:(NSInteger)section {
    SGDSPEffect *e = [self effectIn:section];
    return e && !e.key;
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    return [self isOutput:section] ? SGSectionHeader(table, [self effectIn:section].title) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    return [self isOutput:section] ? SGSectionHeaderHeight() : SGSectionGap;
}

- (UIView *)tableView:(UITableView *)table viewForFooterInSection:(NSInteger)section {
    return [self isOutput:section] ? SGSectionFooter(table, outputNote()) : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    return [self isOutput:section] ? SGSectionFooterHeight(table, outputNote()) : CGFLOAT_MIN;
}

- (SGDSPRow *)rowAt:(NSIndexPath *)path {
    SGDSPEffect *e = [self effectIn:path.section];
    NSInteger index = path.row - (e ? headRows(e) : 0);
    return e && index >= 0 && index < (NSInteger)e.rows.count ? e.rows[(NSUInteger)index] : nil;
}

- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
    // The heads, the values and the errors size themselves; a nil row would read as a slider.
    SGDSPRow *row = [self rowAt:path];
    if (!row) return UITableViewAutomaticDimension;
    // As SGDSPSliderCell lays it out: its text at the cell's width, which the table's margins inset, less 16pt sides.
    CGFloat text = table.bounds.size.width - table.layoutMargins.left - table.layoutMargins.right - 32;
    if (row.kind == SGDSPRowSlider) return 12 + SGSliderTextHeight(SGL(row.title), nil, text) + 6 + 28 + 10;
    if (row.kind == SGDSPRowCurve) return [SGDSPCurveView heightForKey:row.key];
    return UITableViewAutomaticDimension;
}

- (UISwitch *)switchOn:(BOOL)on action:(SEL)action tag:(NSInteger)tag {
    UISwitch *toggle = [UISwitch new];
    toggle.onTintColor = SGAccentFill();
    toggle.on = on;
    toggle.tag = tag;
    [toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    return toggle;
}

// A row with no symbol, so its line fits beside the switch or chevron.
- (void)fillHead:(UITableViewCell *)cell title:(NSString *)title subtitle:(NSString *)subtitle {
    SGFillCell(cell, title, subtitle.length ? subtitle : nil, nil, nil);
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == 0 && path.row == 1) return [self valueCell:table title:SGL(@"Presets") value:@""];
    if (path.section == 0 && path.row == 2) return [self valueCell:table title:SGL(@"Headphones") value:SGDSPHeadphoneSummary()];
    if (path.section == 0) {
        UITableViewCell *cell = SGDequeueCell(table, @"master");
        [self fillHead:cell title:SGL(@"Effects") subtitle:statusLine()];
        cell.accessoryView = [self switchOn:SGDSPSwitch(SGKeyDSP) action:@selector(masterToggled:) tag:0];
        return cell;
    }
    SGDSPEffect *e = [self effectIn:path.section];
    if (!e) {
        UITableViewCell *cell = SGDequeueCell(table, @"reset");
        SGFillActionCell(cell, SGL(@"Reset all effects"), nil, YES);
        return cell;
    }
    if (path.row < headRows(e)) {
        UITableViewCell *cell = SGDequeueCell(table, @"effect");
        [self fillHead:cell title:SGL(e.title) subtitle:SGL(e.subtitle)];
        cell.accessoryView = [self switchOn:SGDSPSwitch(e.key) action:@selector(effectToggled:) tag:path.section];
        return cell;
    }
    SGDSPRow *row = [self rowAt:path];
    if (!row) return [self errorCell:table text:_errors[e.key]];
    switch (row.kind) {
        case SGDSPRowSlider: {
            SGDSPSliderCell *cell = [table dequeueReusableCellWithIdentifier:@"slider"] ?: [[SGDSPSliderCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"slider"];
            cell.backgroundColor = SGCardBackground();
            [cell showRow:row];
            // Output control's sliders do nothing while Effects is off. Its preset stays: one turns Effects on.
            BOOL waits = [self isOutput:path.section] && !SGDSPSwitch(SGKeyDSP);
            [cell showWaiting:waits];
            return cell;
        }
        case SGDSPRowCurve: {
            SGDSPCurveCell *cell = [table dequeueReusableCellWithIdentifier:row.key];
            if (!cell) {
                cell = [[SGDSPCurveCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:row.key];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                cell.curve = [[SGDSPCurveView alloc] initWithKey:row.key];
                [cell.contentView addSubview:cell.curve];
            }
            cell.backgroundColor = SGCardBackground();
            [cell.curve reload];
            return cell;
        }
        case SGDSPRowChoice: {
            NSInteger index = choiceIndex(row);
            NSString *name = index >= 0 && index < (NSInteger)row.names.count ? row.names[(NSUInteger)index] : row.names.firstObject;
            UITableViewCell *cell = SGDequeueCell(table, @"choice");
            [self fillHead:cell title:SGL(row.title) subtitle:nil];
            NSMutableArray<UIAction *> *items = [NSMutableArray array];
            __weak typeof(self) weakSelf = self;
            [row.names enumerateObjectsUsingBlock:^(NSString *each, NSUInteger i, BOOL *stop) {
                UIAction *item = [UIAction actionWithTitle:SGL(each) image:nil identifier:nil handler:^(UIAction *action) {
                    if (row.set) row.set((double)i);
                    else SGDSPSetNumber(row.key, (double)i);
                    [weakSelf.tableView reloadData];
                }];
                if ((NSInteger)i == index) item.state = UIMenuElementStateOn;
                [items addObject:item];
            }];
            SGEndWithMenu(cell, SGMenuButton(SGL(row.title), SGL(name), NO, items), SGL(name));
            return cell;
        }
        case SGDSPRowPage:
            return [self valueCell:table title:SGL(row.title) value:row.value()];
    }
    return SGDequeueCell(table, @"row");
}

// The value at the right end, before a chevron.
- (UITableViewCell *)valueCell:(UITableView *)table title:(NSString *)title value:(NSString *)value {
    UITableViewCell *cell = SGDequeueCell(table, @"value");
    [self fillHead:cell title:title subtitle:nil];
    SGEndWithValue(cell, value.length ? value : nil);
    // Under the title at the accessibility sizes, where the row's own text already says it.
    cell.accessibilityValue = SGAccessibilityTextSize() ? nil : value;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

// Red, the way Settings' warning rows are: the effect's last change did not take, and why.
- (UITableViewCell *)errorCell:(UITableView *)table text:(NSString *)text {
    UITableViewCell *cell = SGDequeueCell(table, @"error");
    SGFillCell(cell, SGL(@"Not applied"), text, SGRed(), @"exclamationmark.triangle.fill");
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    content.secondaryTextProperties.color = SGRed();
    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == (NSInteger)_effects.count + 1) {
        [self confirmReset];
        return;
    }
    if (path.section == 0 && path.row > 0) {
        [self.navigationController pushViewController:path.row == 1 ? SGDSPPresetsPage() : SGDSPHeadphonesPage() animated:YES];
        return;
    }
    SGDSPRow *row = [self rowAt:path];
    if (!row) return;
    if (row.kind == SGDSPRowPage) [self.navigationController pushViewController:row.page() animated:YES];
}

- (BOOL)tableView:(UITableView *)table shouldHighlightRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == (NSInteger)_effects.count + 1 || (path.section == 0 && path.row > 0)) return YES;
    SGDSPRow *row = [self rowAt:path];
    return row && row.kind == SGDSPRowPage;
}

#pragma mark - changes

- (void)masterToggled:(UISwitch *)toggle {
    SGDSPSetSwitch(SGKeyDSP, toggle.on);
    [self showStatus];
    for (UITableViewCell *cell in self.tableView.visibleCells) {
        NSIndexPath *path = [self.tableView indexPathForCell:cell];
        if (!path || ![self isOutput:path.section] || ![cell isKindOfClass:SGDSPSliderCell.class]) continue;
        [(SGDSPSliderCell *)cell showRow:[self rowAt:path]];
        [UIView animateWithDuration:0.2 animations:^{ [(SGDSPSliderCell *)cell showWaiting:!toggle.on]; }];
    }
}

// The effect's rows come in under its switch, or go, rather than the page reloading around them; then the
// card is scrolled into view, as much of it as the screen holds.
- (void)effectToggled:(UISwitch *)toggle {
    NSInteger section = toggle.tag;
    SGDSPEffect *e = [self effectIn:section];
    if (!e.key) return;
    SGDSPSetSwitch(e.key, toggle.on);
    UITableView *table = self.tableView;
    NSInteger before = [self rowCountOf:e];
    [table performBatchUpdates:^{
        if (toggle.on) [self->_open addObject:e.key];
        else [self->_open removeObject:e.key];
        self->_errors[e.key] = toggle.on ? SGDSPError(e.key) : nil;
        NSInteger after = [self rowCountOf:e];
        NSMutableArray<NSIndexPath *> *paths = [NSMutableArray array];
        for (NSInteger i = 1; i < MAX(before, after); i++) [paths addObject:[NSIndexPath indexPathForRow:i inSection:section]];
        if (after > before) [table insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationFade];
        else if (after < before) [table deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationFade];
    } completion:^(BOOL finished) {
        if (!toggle.on) return;
        CGRect card = [table rectForSection:section];
        CGFloat room = table.bounds.size.height - table.adjustedContentInset.top - table.adjustedContentInset.bottom;
        card.size.height = MIN(card.size.height, room);
        [table scrollRectToVisible:card animated:YES];
    }];
}

// Once a second while the page shows: what the engine is doing, and whether an effect's change failed.
- (void)tick {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    [self showStatus];
    UITableView *table = self.tableView;
    [_effects enumerateObjectsUsingBlock:^(SGDSPEffect *e, NSUInteger i, BOOL *stop) {
        if (!e.key || ![self isOpen:e]) return;
        NSString *shown = self->_errors[e.key], *now = SGDSPError(e.key);
        if (shown == now || [shown isEqualToString:now]) return;
        NSIndexPath *path = [NSIndexPath indexPathForRow:1 + (NSInteger)e.rows.count inSection:(NSInteger)i + 1];
        [table performBatchUpdates:^{
            self->_errors[e.key] = now;
            if (shown && now) [table reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationFade];
            else if (now) [table insertRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationFade];
            else [table deleteRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationFade];
        } completion:nil];
    }];
}

// Written into the cell rather than reloaded, so the switch beside it is never swapped under a finger.
// The status wraps, so the row's height is measured again without reloading it.
- (void)showStatus {
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    NSString *status = statusLine();
    if (!content || content.secondaryText == status || [content.secondaryText isEqualToString:status]) return;
    content.secondaryText = status;
    cell.contentConfiguration = content;
    [UIView performWithoutAnimation:^{ [self.tableView performBatchUpdates:nil completion:nil]; }];
}

- (void)confirmReset {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:SGL(@"Reset all effects?")
        message:SGL(@"Every effect goes off, and every value, curve and file choice back to its default. The Effects switch and your imported files stay.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Reset") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        SGDSPResetAll();
        [self readState];
        [UIView transitionWithView:self.tableView duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            [self.tableView reloadData];
        } completion:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    SGPresentDark(alert);
    [self presentViewController:alert animated:YES completion:nil];
}

@end

UIViewController *SGDSPSettingsPage(void) {
    return [SGDSPPage new];
}
