#import <AVFAudio/AVFAudio.h>
#import "Core/SGCore.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Sing/Sing.h"
#import "KaraokePanel.h"
#import "PanelParts.h"
#import "PlayerState.h"
#import "SpeedPitch.h"

static const CGFloat kRowHeight = 56, kGlyph = 24;
static const float kLevelStep = 0.05f;
// As sung holds the thumb this close either side, as on the mic's slider (SGRSingButton.m).
static const float kAsSungCatch = 0.08f;

@interface SGKaraokePanel () <SGPlayerStateObserver>
@end

@implementation SGKaraokePanel {
    BOOL _inSheet, _shown;
    UIImageView *_icon;
    UILabel *_name, *_status;
    UISwitch *_switch;
    SGPanelSlider *_vocals;
    NSArray<SGPanelSlider *> *_instruments;
    NSArray<NSString *> *_keys;   // theirs, in the same order
    CGFloat _height;
    NSInteger _statusLines;
    NSString *_refused;
}

- (instancetype)initInSheet:(BOOL)inSheet {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _inSheet = inSheet;
    self.clipsToBounds = YES;
    self.tintColor = SGPanelPrimary();
    // The sheet's other rows stop growing there; the popover has the room to go on.
    UIContentSizeCategory largest = inSheet ? UIContentSizeCategoryExtraLarge : UIContentSizeCategoryAccessibilityLarge;
    if (inSheet) {
        _icon = [[UIImageView alloc] initWithImage:SGPanelSymbol(@"mic", 18, UIImageSymbolWeightRegular, SGPanelSecondary())];
        _icon.contentMode = UIViewContentModeCenter;
        [self addSubview:_icon];
    }
    _name = SGPanelLabel(SGPanelFont(UIFontTextStyleBody, UIFontWeightRegular, largest), SGPanelPrimary());
    _name.text = SGL(@"Karaoke");
    _status = SGPanelLabel(SGPanelDigits(SGPanelFont(UIFontTextStyleFootnote, UIFontWeightRegular, largest)), SGPanelSecondary());
    // At the accessibility sizes its longer words need a second line, which the row always has room for, so that nothing
    // moves as they change.
    _statusLines = !inSheet && UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory) ? 2 : 1;
    _status.numberOfLines = _statusLines;
    _switch = [UISwitch new];
    [_switch addTarget:self action:@selector(switched) forControlEvents:UIControlEventValueChanged];
    // The switch reads both out (refresh).
    _name.isAccessibilityElement = _status.isAccessibilityElement = NO;
    for (UIView *view in @[_name, _status, _switch]) [self addSubview:view];

    _vocals = [self add:[[SGPanelSlider alloc] initWithName:SGL(@"Vocals") min:0 max:2 normal:1 step:2 * kLevelStep
                                                   minImage:@"music.note" maxImage:@"music.mic" largest:largest]];
    _keys = @[SGKeySingDrums, SGKeySingBass, SGKeySingOther];
    NSMutableArray<SGPanelSlider *> *instruments = [NSMutableArray array];
    for (NSString *name in @[SGL(@"Drums"), SGL(@"Bass"), SGL(@"Other")]) {
        [instruments addObject:[self add:[[SGPanelSlider alloc] initWithName:name min:0 max:1 normal:1 step:2 * kLevelStep
                                                                    minImage:@"speaker" maxImage:@"speaker.wave.3" largest:largest]]];
    }
    _instruments = instruments;

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(refresh) name:SGSingChangedNotification object:nil];
    // Posted on the audio session's thread. While Karaoke is off, Sing says nothing of a route.
    [center addObserver:self selector:@selector(refreshSoon) name:AVAudioSessionRouteChangeNotification object:nil];
    for (NSNotificationName name in @[UIApplicationDidEnterBackgroundNotification, UIApplicationDidBecomeActiveNotification]) {
        [center addObserver:self selector:@selector(show) name:name object:nil];
    }
    SGAddPlayerStateObserver(self);
    [self refresh];
    return self;
}

- (SGPanelSlider *)add:(SGPanelSlider *)line {
    [line.slider addTarget:self action:@selector(moved:) forControlEvents:UIControlEventValueChanged];
    [line.slider addTarget:self action:@selector(released:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [line.value addTarget:self action:@selector(reset:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:line];
    return line;
}

- (void)dealloc {
    if (_shown) SGSingInstrumentsShown(NO);
}

#pragma mark - what it shows

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self refresh];
}

// A move to another device alone is no change to the player's observers.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    NSString *refused = SGSingRefusedText();
    if (refused != _refused && ![refused isEqualToString:_refused]) [self refresh];
}

- (void)refreshSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}

// On the sheet the vocals alone, so that Spotify's rows stay in reach.
- (NSArray<SGPanelSlider *> *)lines {
    if (_inSheet) return SGSingOn() ? @[_vocals] : @[];
    return SGStagePartsApart() ? [@[_vocals] arrayByAddingObjectsFromArray:_instruments] : @[_vocals];
}

- (CGFloat)rowHeight {
    return MAX(kRowHeight, ceil(_name.font.lineHeight) + _statusLines * ceil(_status.font.lineHeight) + 2 * SGPanelGrid);
}

- (float)levelOf:(SGPanelSlider *)line {
    return line == _vocals ? SGSingLevel() : SGSingInstrument(_keys[[_instruments indexOfObject:line]]);
}

- (void)refresh {
    NSString *refused = _refused = SGSingRefusedText();
    BOOL on = SGSingOn();
    SGSingState state = SGSingCurrentState();
    NSString *status = refused ?: SGSingShortStatusText();
    _status.text = status;
    _status.textColor = !refused && (state == SGSingStateFailed || state == SGSingStateHot) ? UIColor.systemOrangeColor : SGPanelSecondary();
    BOOL plain = [status isEqualToString:SGL(on ? @"On" : @"Off")];
    _switch.accessibilityLabel = plain ? _name.text : [NSString stringWithFormat:@"%@, %@", _name.text, status];
    if (_switch.on != on) [_switch setOn:on animated:self.window != nil];
    _switch.enabled = on || !refused;   // one left on can always be turned off
    for (SGPanelSlider *line in [@[_vocals] arrayByAddingObjectsFromArray:_instruments]) {
        if (!line.slider.tracking) line.slider.value = [self levelOf:line];
        line.slider.enabled = !refused;
        line.alpha = refused ? 0.4 : 1;
        [self showLevelOf:line];
    }
    [self show];
    [self fit];
}

- (void)showLevelOf:(SGPanelSlider *)line {
    float level = [self levelOf:line];
    NSString *text = line == _vocals ? SGSingLevelText(level) : [NSString stringWithFormat:@"%.0f%%", level * 100];
    [line showValue:text];
    line.slider.accessibilityValue = text;
    line.value.enabled = line.slider.enabled && level != 1;
}

- (void)fit {
    NSArray<SGPanelSlider *> *lines = [self lines];
    CGFloat height = [self rowHeight];
    for (SGPanelSlider *line in lines) height += line.height;
    if (lines.count) height += SGPanelBottom;
    if (height == _height) return;
    _height = height;
    [self setNeedsLayout];
    if (self.resized) self.resized();
}

- (CGFloat)height {
    return _height;
}

// Combined runs its second model for the instruments' levels while they are in sight, as for those on Karaoke's page.
- (void)show {
    BOOL shown = self.window && !self.hidden && [self lines].count > 1 && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground;
    if (shown == _shown) return;
    _shown = shown;
    SGSingInstrumentsShown(shown);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self show];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, row = [self rowHeight], x = SGPanelSide;
    if (_icon) {
        _icon.frame = CGRectMake(x, (row - kGlyph) / 2, kGlyph, kGlyph);
        x = CGRectGetMaxX(_icon.frame) + SGPanelSide;
    }
    CGSize toggle = [_switch sizeThatFits:CGSizeZero];
    _switch.frame = CGRectMake(width - SGPanelSide - toggle.width, (row - toggle.height) / 2, toggle.width, toggle.height);
    CGFloat name = ceil(_name.font.lineHeight), status = _statusLines * ceil(_status.font.lineHeight), text = CGRectGetMinX(_switch.frame) - SGPanelGrid - x;
    CGFloat top = (row - name - status) / 2;
    status = MIN(status, ceil([_status sizeThatFits:CGSizeMake(text, CGFLOAT_MAX)].height));
    _name.frame = CGRectMake(x, top, text, name);
    _status.frame = CGRectMake(x, top + name, text, status);
    CGFloat y = row;
    NSArray<SGPanelSlider *> *lines = [self lines];
    for (SGPanelSlider *line in [@[_vocals] arrayByAddingObjectsFromArray:_instruments]) {
        line.hidden = ![lines containsObject:line];
        // The hidden ones too, so that one that comes up is in its place already.
        line.frame = CGRectMake(0, y, width, line.height);
        y += line.height;
    }
    if (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) SGPanelMirror(self, width);
}

#pragma mark - what it does

- (void)switched {
    SGSetSingOn(_switch.on);
    SGPlayFeedback(SGFeedbackDetent);
}

- (void)set:(float)level of:(SGPanelSlider *)line {
    float before = [self levelOf:line];
    if (level == before) return;
    if (level == 1 || before == 1) SGPlayFeedback(SGFeedbackDetent);
    if (line == _vocals) SGSetSingLevel(level);
    else SGSetSingInstrument(_keys[[_instruments indexOfObject:line]], level);
    // Off, no level is heard.
    if (level != 1 && !SGSingOn()) SGSetSingOn(YES);
    [self showLevelOf:line];
}

static SGPanelSlider *lineOf(UIView *part) {
    return (SGPanelSlider *)part.superview;
}

- (void)moved:(UISlider *)slider {
    SGPanelSlider *line = lineOf(slider);
    float level = roundf(slider.value / kLevelStep) * kLevelStep;
    if (line == _vocals && fabsf(slider.value - 1) <= kAsSungCatch) slider.value = level = 1;
    [self set:level of:line];
}

- (void)released:(UISlider *)slider {
    slider.value = [self levelOf:lineOf(slider)];
}

- (void)reset:(UIButton *)value {
    SGPanelSlider *line = lineOf(value);
    [self set:1 of:line];
    [line.slider setValue:1 animated:YES];
}

@end

#pragma mark - the popover

@interface SGKaraokePanelPopover : UIViewController
@end

@implementation SGKaraokePanelPopover {
    SGKaraokePanel *_panel;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _panel = [[SGKaraokePanel alloc] initInSheet:NO];
    __weak typeof(self) weakSelf = self;
    _panel.resized = ^{ [weakSelf fit]; };
    [self fit];
    return self;
}

- (void)fit {
    self.preferredContentSize = CGSizeMake(SGPanelWidth, SGPanelTop() + _panel.height);
    [self.viewIfLoaded setNeedsLayout];
}

- (void)loadView {
    UIScrollView *scroll = [UIScrollView new];
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways;   // the popover's arrow, on any side
    scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [scroll addSubview:_panel];
    self.view = scroll;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIScrollView *scroll = (UIScrollView *)self.view;
    CGFloat width = UIEdgeInsetsInsetRect(scroll.bounds, scroll.adjustedContentInset).size.width;
    _panel.frame = CGRectMake(0, SGPanelTop(), width, _panel.height);
    scroll.contentSize = CGSizeMake(width, CGRectGetMaxY(_panel.frame));
    SGPlayerStylePanel(scroll);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGPlayerStylePanel(self.view);
    [(UIScrollView *)self.view flashScrollIndicators];
}

@end

UIViewController *SGKaraokePanelController(void) {
    return [SGKaraokePanelPopover new];
}
