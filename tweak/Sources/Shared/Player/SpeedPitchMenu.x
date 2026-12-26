// The player's more menu gets Speed and pitch, under either look: one row in Spotify's own context menu
// sheet that opens, right there in the sheet, onto two sliders, the playback speed and the pitch
// (SpeedPitch.x applies them).
//
// The sheet is Spotify's ContextMenu_InternalImpl.ContextMenuViewController, a table of its rows
// (ContextMenuTableView, sized to its content). Its rows come from Swift item factories with no way in,
// so the block is the table's header view, or its footer when Spotify already uses the header, and is
// laid out by hand at the table's width. Opening and closing it resizes the header inside a table update,
// so the rows under it move with it, and the table's intrinsic size is invalidated for the sheet to
// follow.
//
// Only the menu the player's more button opens gets it: the button (id=Context menu,
// trees/lyrics.txt:183, an Encore Tertiary button in NowPlaying_ModesImpl.HeaderElementsUnit) is watched
// from here under either look, and the first menu that comes up within a few seconds of its tap is the
// player's. The presenter is not a test: every sheet the player puts up comes from its
// NowPlayingOverlayContainer, the ⋯ card's own pages too (its Sleep timer is a context menu sheet of its own,
// which took the block as well, "tapped 0" in the log). The first time, the menu's structure is logged,
// since no recorded tree shows it yet.
//
// The block is drawn from its own measures and type (below), not from the redesign's Kit, so it sits on
// Spotify's sheet under either look.
//
// Under both, while Karaoke can run on what plays (SGSingMenuOffered), a row right under the block switches it, and the
// vocals' level is under the row while it is on (KaraokePanel.m).
//
// Under the redesign, with the player's background Fluid or Animated, a row under the block switches
// Animated artwork (SpeedPitch.h), which the redesign's PlayerMotion.x defines.
//
// Under both, for a song with timed lyrics, a row starts them in Picture in Picture (Shared/LyricsPiP) and closes the
// sheet.
//
// The redesign shows the player's sheet as the system menu, with speed, pitch, reverb and Animated artwork
// as items of its own (Redesigned/Player/PlayerMenu.m), so the block stays out of a sheet shown that way
// and comes in only if the sheet itself is shown after all (SGPlayerMenuReplaced).
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AudioEffects/AudioEffects.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/LyricsPiP/LyricsPiP.h"
#import "Shared/Sing/Sing.h"
#import "Shared/SponsorBlock/SGSponsorBlockEditor.h"
#import "KaraokePanel.h"
#import "PanelParts.h"
#import "SpeedPitch.h"

// A menu this soon after the more button's tap is the player's.
static const NSTimeInterval kMenuAfterTap = 3;
static const CGFloat kRowHeight = 56, kSwitchRowHeight = 44;
static const NSTimeInterval kOpenDuration = 0.45;   // a spring that settles without overshooting

static void animateOpen(void (^animations)(void), void (^completion)(BOOL finished)) {
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [UIView performWithoutAnimation:animations];
        if (completion) completion(YES);
        return;
    }
    [UIView animateWithDuration:kOpenDuration delay:0 usingSpringWithDamping:1 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations completion:completion];
}
static const float kMinSpeed = 0.5f, kMaxSpeed = 2, kSpeedStep = 0.05f;
static const float kMaxPitch = 12, kReverbStep = 5;
// Speed is applied at most this often while the slider moves.
static const NSTimeInterval kSpeedInterval = 0.05;

static NSTimeInterval sg_moreTappedAt;
static BOOL sg_offersPiP;   // the sheet up has the lyrics' row, decided as its block is made
static BOOL sg_open;
static char kBlockKey, kDecidedKey, kWatchedKey, kShownAtKey, kRowsInKey;

#pragma mark - the block

@interface SGSpeedPitchView : UIView
@property (nonatomic, weak) UITableView *table;
@property (nonatomic) BOOL inFooter;
// The sliders alone, always open, for the redesign's panel under the ⋯ (SGPlayerShowSpeedPitchPanel).
@property (nonatomic) BOOL panelOnly;
@end

@implementation SGSpeedPitchView {
    UIControl *_row;
    UIImageView *_icon, *_chevron;
    UILabel *_title, *_summary;
    UIView *_panel;
    SGPanelSlider *_speedLine, *_pitchLine, *_reverbLine;
    UISlider *_speed, *_pitch, *_reverb;   // theirs
    UILabel *_followsName, *_keepsName;
    UISwitch *_follows, *_keeps;
    SGKaraokePanel *_karaoke;
    UIView *_animatedRow;
    UISwitch *_animated;
    UIControl *_pipRow;
    UIImageView *_pipIcon;
    UILabel *_pipName;
    UIButton *_sponsorBlock;
    float _shownSpeed, _shownPitch, _shownReverb;
    NSTimeInterval _speedSentAt;
    BOOL _speedPending;
    NSSet<UISlider *> *_dropped;   // under a finger since before the song changed: moved for that one, not this
}

- (SGPanelSlider *)add:(SGPanelSlider *)line reset:(SEL)reset {
    [line.slider addTarget:self action:@selector(sliderMoved:) forControlEvents:UIControlEventValueChanged];
    [line.slider addTarget:self action:@selector(sliderReleased:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [line.value addTarget:self action:reset forControlEvents:UIControlEventTouchUpInside];
    [_panel addSubview:line];
    return line;
}

// The three sliders, Pitch follows speed and Keep speed & pitch for song.
- (CGFloat)panelHeight {
    return _speedLine.height + _pitchLine.height + _reverbLine.height + 2 * kSwitchRowHeight + SGPanelBottom;
}

// A row under the block: its glyph, its name and its switch, in that order (placeSwitchRow).
- (UIView *)switchRow:(UISwitch *)toggle named:(NSString *)name symbol:(NSString *)glyph {
    UIView *row = [UIView new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:SGPanelSymbol(glyph, 18, UIImageSymbolWeightRegular, SGPanelSecondary())];
    icon.contentMode = UIViewContentModeCenter;
    UILabel *label = SGPanelLabel(SGPanelFont(UIFontTextStyleBody, UIFontWeightRegular, UIContentSizeCategoryExtraLarge), SGPanelPrimary());
    label.text = name;
    toggle.accessibilityLabel = name;
    for (UIView *view in @[icon, label, toggle]) [row addSubview:view];
    [self addSubview:row];
    return row;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.clearColor;
    // Nothing here draws in the tint: every color is set on the view that draws it, and the glyphs have
    // theirs painted in rather than tinted. The row came up in the system blue for a moment as the sheet
    // appeared on the phone (issue #68), which is the tint a view inherits when nothing up the sheet sets
    // one. The block's own tint is white as well, for whatever UIKit draws in it (the sliders' parts).
    self.tintColor = SGPanelPrimary();

    _row = [UIControl new];
    [_row addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [_row addTarget:self action:@selector(rowHighlight:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [_row addTarget:self action:@selector(rowUnhighlight:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    _row.isAccessibilityElement = YES;
    _row.accessibilityTraits = UIAccessibilityTraitButton;
    [self addSubview:_row];

    _icon = [[UIImageView alloc] initWithImage:SGPanelSymbol(@"slider.horizontal.3", 20, UIImageSymbolWeightRegular, SGPanelSecondary())];
    _icon.contentMode = UIViewContentModeCenter;
    _title = SGPanelLabel(SGPanelFont(UIFontTextStyleBody, UIFontWeightRegular, UIContentSizeCategoryExtraLarge), SGPanelPrimary());
    _title.text = SGL(@"Speed and pitch");
    _summary = SGPanelLabel(SGPanelDigits(SGPanelFont(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryExtraLarge)), SGPanelSecondary());
    _chevron = [[UIImageView alloc] initWithImage:SGPanelSymbol(@"chevron.down", 13, UIImageSymbolWeightSemibold, SGPanelSecondary())];
    _chevron.contentMode = UIViewContentModeCenter;
    for (UIView *view in @[_icon, _title, _summary, _chevron]) {
        view.userInteractionEnabled = NO;
        [_row addSubview:view];
    }

    _panel = [UIView new];
    [self addSubview:_panel];
    UIContentSizeCategory largest = UIContentSizeCategoryExtraLarge;
    _speedLine = [self add:[[SGPanelSlider alloc] initWithName:SGL(@"Speed") min:kMinSpeed max:kMaxSpeed normal:1 step:kSpeedStep
                                                      minImage:@"tortoise.fill" maxImage:@"hare.fill" largest:largest] reset:@selector(resetSpeed)];
    _pitchLine = [self add:[[SGPanelSlider alloc] initWithName:SGL(@"Pitch") min:-kMaxPitch max:kMaxPitch normal:0 step:1
                                                      minImage:@"arrow.down" maxImage:@"arrow.up" largest:largest] reset:@selector(resetPitch)];
    _reverbLine = [self add:[[SGPanelSlider alloc] initWithName:SGL(@"Reverb") min:0 max:100 normal:0 step:kReverbStep
                                                       minImage:@"speaker" maxImage:@"building.columns" largest:largest] reset:@selector(resetReverb)];
    _speed = _speedLine.slider;
    _pitch = _pitchLine.slider;
    _reverb = _reverbLine.slider;
    UIFont *nameFont = SGPanelFont(UIFontTextStyleSubheadline, UIFontWeightRegular, largest);
    _followsName = SGPanelLabel(nameFont, SGPanelPrimary());
    _followsName.text = SGL(@"Pitch follows speed");
    _follows = [UISwitch new];
    _follows.accessibilityLabel = _followsName.text;
    [_follows addTarget:self action:@selector(followsChanged) forControlEvents:UIControlEventValueChanged];
    _keepsName = SGPanelLabel(nameFont, SGPanelPrimary());
    _keepsName.text = SGL(@"Keep speed & pitch for song");
    _keepsName.adjustsFontSizeToFitWidth = YES;
    _keeps = [UISwitch new];
    _keeps.accessibilityLabel = _keepsName.text;
    _keeps.accessibilityHint = SGL(@"The song starts with this speed and pitch each time. Other songs keep theirs.");
    [_keeps addTarget:self action:@selector(keepsChanged) forControlEvents:UIControlEventValueChanged];
    for (UIView *view in @[_followsName, _follows, _keepsName, _keeps]) [_panel addSubview:view];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(songChanged) name:SGPlayerSongSpeedDidChangeNotification object:nil];

    if (SGSingMenuOffered()) {
        _karaoke = [[SGKaraokePanel alloc] initInSheet:YES];
        __weak SGSpeedPitchView *weakSelf = self;
        _karaoke.resized = ^{
            SGSpeedPitchView *view = weakSelf;
            if (!view) return;
            [view fitSheetTo:view->_karaoke focus:nil];
        };
        [self addSubview:_karaoke];
    }

    if (SGPlayerMenuOffersAnimatedArtwork()) {
        _animated = [UISwitch new];
        [_animated addTarget:self action:@selector(animatedChanged) forControlEvents:UIControlEventValueChanged];
        _animatedRow = [self switchRow:_animated named:SGL(@"Animated artwork") symbol:@"play.rectangle.on.rectangle"];
    }

    if (sg_offersPiP) {
        UIAction *action = SGLyricsPiPAction();
        _pipRow = [UIControl new];
        [_pipRow addTarget:self action:@selector(startPiP) forControlEvents:UIControlEventTouchUpInside];
        [_pipRow addTarget:self action:@selector(rowHighlight:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [_pipRow addTarget:self action:@selector(rowUnhighlight:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        _pipRow.isAccessibilityElement = YES;
        _pipRow.accessibilityTraits = UIAccessibilityTraitButton;
        _pipRow.accessibilityLabel = action.title;
        _pipIcon = [[UIImageView alloc] initWithImage:SGPanelSymbol(@"pip", 18, UIImageSymbolWeightRegular, SGPanelSecondary())];
        _pipIcon.contentMode = UIViewContentModeCenter;
        _pipName = SGPanelLabel(SGPanelFont(UIFontTextStyleBody, UIFontWeightRegular, UIContentSizeCategoryExtraLarge), SGPanelPrimary());
        _pipName.text = action.title;
        for (UIView *view in @[_pipIcon, _pipName]) [_pipRow addSubview:view];
        [self addSubview:_pipRow];
    }

    // An episode's sheet, with SponsorBlock's submit and vote on.
    if (SGSponsorBlockContributeAvailable()) {
        UIButtonConfiguration *configuration = UIButtonConfiguration.plainButtonConfiguration;
        configuration.title = @"SponsorBlock";
        configuration.image = SGPanelSymbol(@"shield.lefthalf.filled", 18, UIImageSymbolWeightRegular, SGPanelSecondary());
        configuration.imagePadding = SGPanelSide;
        configuration.baseForegroundColor = SGPanelPrimary();
        configuration.contentInsets = NSDirectionalEdgeInsetsMake(0, SGPanelSide, 0, SGPanelSide);
        _sponsorBlock = [UIButton buttonWithConfiguration:configuration primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
            SGSponsorBlockShowContribute();
        }]];
        _sponsorBlock.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        [self addSubview:_sponsorBlock];
    }

    [self refresh];
    return self;
}

// By the rows it was made with: a song that starts while the sheet is up can take what offered one away.
- (CGFloat)heightOpen:(BOOL)open {
    return kRowHeight + (open ? [self panelHeight] : 0)
         + _karaoke.height + (_animatedRow ? kRowHeight : 0) + (_sponsorBlock ? kRowHeight : 0) + (_pipRow ? kRowHeight : 0);
}

// Set after init, which drew the values for the sheet's closed block: drawn again open.
- (void)setPanelOnly:(BOOL)panelOnly {
    _panelOnly = panelOnly;
    // Karaoke has a panel of its own there.
    [_karaoke removeFromSuperview];
    _karaoke = nil;
    [self showValues];
    [self setNeedsLayout];
}

static void placeSwitchRow(UIView *row, CGFloat y, CGFloat width) {
    UIView *icon = row.subviews[0], *name = row.subviews[1], *toggle = row.subviews[2];
    row.frame = CGRectMake(0, y, width, kRowHeight);
    icon.frame = CGRectMake(SGPanelSide, (kRowHeight - 24) / 2, 24, 24);
    CGSize size = [toggle sizeThatFits:CGSizeZero];
    toggle.frame = CGRectMake(width - SGPanelSide - size.width, (kRowHeight - size.height) / 2, size.width, size.height);
    CGFloat x = CGRectGetMaxX(icon.frame) + SGPanelSide;
    name.frame = CGRectMake(x, 0, MAX(0, CGRectGetMinX(toggle.frame) - SGPanelGrid - x), kRowHeight);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, side = SGPanelSide;
    _row.frame = CGRectMake(0, 0, width, kRowHeight);
    _icon.frame = CGRectMake(side, (kRowHeight - 24) / 2, 24, 24);
    _chevron.frame = CGRectMake(width - side - 20, (kRowHeight - 20) / 2, 20, 20);
    CGFloat titleX = side + 24 + side;
    CGFloat titleWidth = MIN([_title sizeThatFits:CGSizeMake(CGFLOAT_MAX, kRowHeight)].width, CGRectGetMinX(_chevron.frame) - titleX - SGPanelGrid);
    _title.frame = CGRectMake(titleX, 0, titleWidth, kRowHeight);
    CGFloat summaryX = CGRectGetMaxX(_title.frame) + SGPanelGrid;
    _summary.frame = CGRectMake(summaryX, 0, MAX(0, CGRectGetMinX(_chevron.frame) - SGPanelGrid - summaryX), kRowHeight);

    _row.hidden = self.panelOnly;
    _animatedRow.hidden = _pipRow.hidden = self.panelOnly;
    _sponsorBlock.hidden = self.panelOnly;
    _panel.frame = CGRectMake(0, self.panelOnly ? SGPanelTop() : kRowHeight, width, [self panelHeight]);
    CGFloat y = 0;
    for (SGPanelSlider *line in @[_speedLine, _pitchLine, _reverbLine]) {
        line.frame = CGRectMake(0, y, width, line.height);
        y += line.height;
    }
    CGSize toggle = [_follows sizeThatFits:CGSizeZero];
    for (NSArray<UIView *> *line in @[@[_followsName, _follows], @[_keepsName, _keeps]]) {
        line[1].frame = CGRectMake(width - side - toggle.width, y + (kSwitchRowHeight - toggle.height) / 2, toggle.width, toggle.height);
        line[0].frame = CGRectMake(side, y, CGRectGetMinX(line[1].frame) - side - SGPanelGrid, kSwitchRowHeight);
        y += kSwitchRowHeight;
    }

    CGFloat below = sg_open ? CGRectGetMaxY(_panel.frame) : kRowHeight;
    _karaoke.frame = CGRectMake(0, below, width, _karaoke.height);
    below += _karaoke.height;
    if (_animatedRow) {
        placeSwitchRow(_animatedRow, below, width);
        below += kRowHeight;
    }
    _pipRow.frame = CGRectMake(0, below, width, kRowHeight);
    _pipIcon.frame = _icon.frame;
    _pipName.frame = CGRectMake(titleX, 0, MAX(0, width - side - titleX), kRowHeight);
    _sponsorBlock.frame = CGRectMake(0, self.bounds.size.height - kRowHeight, width, kRowHeight);

    BOOL mirrored = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _summary.textAlignment = mirrored ? NSTextAlignmentLeft : NSTextAlignmentRight;
    if (!mirrored) return;
    for (UIView *row in @[_row, _panel]) SGPanelMirror(row, width);
    SGPanelMirror(_animatedRow, width);
    SGPanelMirror(_pipRow, width);
}

#pragma mark state

float SGPlayerReverb(void) {
    return SGDSPSwitch(SGKeyDSP) && SGDSPSwitch(SGKeyDSPReverb) ? roundf(SGDSPNumber(SGKeyDSPReverbAmount)) : 0;
}

void SGPlayerSetReverb(float amount) {
    if (amount > 0) {
        SGDSPSetNumber(SGKeyDSPReverbAmount, amount);
        if (!SGDSPSwitch(SGKeyDSPReverb)) SGDSPSetSwitch(SGKeyDSPReverb, YES);
        if (!SGDSPSwitch(SGKeyDSP)) SGDSPSetSwitch(SGKeyDSP, YES);
    } else if (SGDSPSwitch(SGKeyDSPReverb)) {
        SGDSPSetSwitch(SGKeyDSPReverb, NO);
    }
}

static float snappedSpeed(float value) {
    float speed = roundf(value / kSpeedStep) * kSpeedStep;
    return fabsf(speed - 1) < kSpeedStep * 0.6f ? 1 : speed;
}

static NSString *speedText(float speed) {
    return [NSString stringWithFormat:@"%.2f×", speed];
}

static NSString *pitchText(float pitch) {
    if (pitch == 0) return @"0";
    return [NSString stringWithFormat:@"%@%.0f", pitch > 0 ? @"+" : @"−", fabsf(pitch)];
}

- (BOOL)holds:(UISlider *)slider {
    return slider.tracking && ![_dropped containsObject:slider];
}

- (void)songChanged {
    _speedPending = NO;
    _dropped = [NSSet setWithArray:[@[_speed, _pitch] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tracking == YES"]]];
    [self refresh];
}

// What the player and the pitch say now, onto the controls (not while a finger is on one).
- (void)refresh {
    BOOL speedAllowed = SGPlayerSpeedAllowed(), pitchAvailable = SGPlayerPitchAvailable();
    if (![self holds:_speed]) _shownSpeed = snappedSpeed(SGPlayerSpeed());
    if (![self holds:_pitch]) _shownPitch = SGPlayerPitch();
    if (!_reverb.tracking) _shownReverb = SGPlayerReverb();
    _reverb.value = _shownReverb;
    _speed.value = _shownSpeed;
    _pitch.value = _shownPitch;
    _speed.enabled = speedAllowed;
    _pitch.enabled = pitchAvailable;
    _speed.alpha = speedAllowed ? 1 : 0.4;
    // Following needs the speed's unit, which the in place fallback does not have.
    _follows.on = SGPlayerPitchFollowsSpeed();
    _follows.enabled = speedAllowed;
    _follows.alpha = _followsName.alpha = speedAllowed ? 1 : 0.4;
    BOOL canKeep = SGPlayerSongCanKeepSpeed();
    _keeps.on = canKeep && SGPlayerSongKeepsSpeed();
    _keeps.enabled = canKeep;
    _keeps.alpha = _keepsName.alpha = canKeep ? 1 : 0.4;
    _animated.on = SGPlayerMenuAnimatedArtwork();
    [self showValues];
}

- (void)showValues {
    BOOL speedAllowed = SGPlayerSpeedAllowed(), pitchAvailable = SGPlayerPitchAvailable();
    // While pitch follows a speed that is not normal, the speed sets the pitch and the semitones are not
    // played (SGTimePitch.h), so the slider stands aside and nothing claims them.
    BOOL following = speedAllowed && _follows.on && _shownSpeed != 1;
    float pitch = following ? 0 : _shownPitch;
    [_speedLine showValue:speedAllowed ? speedText(_shownSpeed) : SGL(@"Unavailable here")];
    [_pitchLine showValue:!pitchAvailable ? SGL(@"Unavailable") : following ? SGL(@"Follows speed") : [pitchText(pitch) stringByAppendingString:pitch ? @" st" : @""]];
    BOOL pitchFree = pitchAvailable && !following;
    _pitch.enabled = pitchFree;
    _pitch.alpha = pitchFree ? 1 : 0.4;
    _speedLine.value.enabled = speedAllowed && _shownSpeed != 1;
    _pitchLine.value.enabled = pitchFree && pitch != 0;
    NSString *reverb = _shownReverb > 0 ? [NSString stringWithFormat:@"%.0f%%", _shownReverb] : SGL(@"Off");
    [_reverbLine showValue:reverb];
    _reverbLine.value.enabled = _shownReverb > 0;
    _reverb.accessibilityValue = reverb;
    _speed.accessibilityValue = speedAllowed ? speedText(_shownSpeed) : SGL(@"Unavailable");
    _pitch.accessibilityValue = following ? SGL(@"Follows speed") : pitch == 0 ? SGL(@"Original pitch")
                                : [NSString stringWithFormat:pitch > 0 ? SGL(@"%.0f semitones up") : SGL(@"%.0f semitones down"), fabsf(pitch)];

    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    if (_shownSpeed != 1) [changed addObject:speedText(_shownSpeed)];
    if (pitch != 0) [changed addObject:[pitchText(pitch) stringByAppendingString:@" st"]];
    if (_shownReverb > 0) [changed addObject:SGL(@"Reverb")];
    _summary.text = sg_open ? nil : [changed componentsJoinedByString:@"  "];
    _row.accessibilityLabel = [[@[SGL(@"Speed and pitch")] arrayByAddingObjectsFromArray:changed] componentsJoinedByString:@", "];
    _row.accessibilityValue = sg_open ? SGL(@"Expanded") : SGL(@"Collapsed");
    _chevron.transform = sg_open ? CGAffineTransformMakeRotation(M_PI) : CGAffineTransformIdentity;
    _panel.alpha = sg_open || self.panelOnly ? 1 : 0;
    _panel.accessibilityElementsHidden = !sg_open && !self.panelOnly;
}

#pragma mark actions

- (void)rowHighlight:(UIControl *)row {
    row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

- (void)rowUnhighlight:(UIControl *)row {
    [UIView animateWithDuration:0.2 animations:^{ row.backgroundColor = UIColor.clearColor; }];
}

- (void)toggle {
    sg_open = !sg_open;
    if (sg_open) [self refresh];
    [self fitSheetTo:sg_open ? self : nil focus:sg_open ? _speed : nil];
    SGLog(@"speed and pitch: speed and pitch %@, table %.0f tall showing %.0f", sg_open ? @"opened" : @"closed", self.table.contentSize.height, self.table.bounds.size.height);
}

// The block at the height its rows take now, the sheet's rows moving with it, then `part` of it scrolled to and VoiceOver
// moved to `focus`, where given.
- (void)fitSheetTo:(UIView *)part focus:(UIView *)focus {
    UITableView *table = self.table;
    CGRect frame = self.frame;
    frame.size.height = [self heightOpen:sg_open];
    animateOpen(^{
        [table beginUpdates];
        self.frame = frame;
        if (self.inFooter) table.tableFooterView = self;
        else table.tableHeaderView = self;
        [self showValues];
        [self layoutIfNeeded];
        [table endUpdates];
    }, ^(BOOL finished) {
        if (part) [table scrollRectToVisible:[table convertRect:part.bounds fromView:part] animated:YES];
    });
    [table invalidateIntrinsicContentSize];
    UIView *sheet = table.superview;
    for (int i = 0; sheet && i < 4; i++, sheet = sheet.superview) [sheet setNeedsLayout];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, focus);
}

- (void)sendSpeed {
    _speedPending = NO;
    _speedSentAt = CACurrentMediaTime();
    SGSetPlayerSpeed(_shownSpeed);
    SGRememberPlayerSpeed();
    if (!_speed.tracking) SGTellPlayerSpeed();   // a slide is told once, as the finger lets go
}

- (void)sliderMoved:(UISlider *)slider {
    if ([_dropped containsObject:slider]) {
        slider.value = slider == _speed ? _shownSpeed : _shownPitch;
        return;
    }
    if (slider == _speed) {
        float speed = snappedSpeed(slider.value);
        if (speed == _shownSpeed) return;
        if (speed == 1 || _shownSpeed == 1) SGPlayFeedback(SGFeedbackDetent);
        _shownSpeed = speed;
        NSTimeInterval wait = kSpeedInterval - (CACurrentMediaTime() - _speedSentAt);
        if (wait <= 0) [self sendSpeed];
        else if (!_speedPending) {
            _speedPending = YES;
            __weak SGSpeedPitchView *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SGSpeedPitchView *view = weakSelf;
                if (view && view->_speedPending) [view sendSpeed];
            });
        }
    } else if (slider == _reverb) {
        float amount = roundf(slider.value / kReverbStep) * kReverbStep;
        if (amount == _shownReverb) return;
        if (amount == 0 || _shownReverb == 0) SGPlayFeedback(SGFeedbackDetent);
        _shownReverb = amount;
        SGPlayerSetReverb(amount);
    } else {
        float pitch = roundf(slider.value);
        if (pitch == _shownPitch) return;
        if (pitch == 0 || _shownPitch == 0) SGPlayFeedback(SGFeedbackDetent);
        _shownPitch = pitch;
        SGSetPlayerPitch(pitch);
        SGRememberPlayerPitch();
    }
    [self showValues];
}

- (void)sliderReleased:(UISlider *)slider {
    if ([_dropped containsObject:slider]) {
        NSMutableSet *left = [_dropped mutableCopy];
        [left removeObject:slider];
        _dropped = left;
        return;
    }
    if (slider == _speed) {
        slider.value = _shownSpeed;
        if (_speedPending || snappedSpeed(SGPlayerSpeed()) != _shownSpeed) [self sendSpeed];
        SGTellPlayerSpeed();
    } else if (slider == _reverb) {
        slider.value = _shownReverb;
    } else {
        slider.value = _shownPitch;
    }
}

- (void)resetReverb {
    _shownReverb = 0;
    SGPlayerSetReverb(0);
    [_reverb setValue:0 animated:YES];
    [self showValues];
}

- (void)animatedChanged {
    SGPlayerMenuSetAnimatedArtwork(_animated.on);
    SGPlayFeedback(SGFeedbackDetent);
}

- (void)startPiP {
    [SGLyricsPiPAction() performWithSender:_pipRow target:nil];
    UIResponder *owner = self;
    while (owner && ![owner isKindOfClass:UIViewController.class]) owner = owner.nextResponder;
    [(UIViewController *)owner dismissViewControllerAnimated:YES completion:nil];
}

- (void)followsChanged {
    SGSetPlayerPitchFollowsSpeed(_follows.on);
    SGPlayFeedback(SGFeedbackDetent);
    [self refresh];
}

- (void)keepsChanged {
    SGPlayerSetSongKeepsSpeed(_keeps.on);
    SGPlayFeedback(SGFeedbackDetent);
    [self refresh];
}

- (void)resetSpeed {
    _shownSpeed = 1;
    [self sendSpeed];
    [_speed setValue:1 animated:YES];
    [self showValues];
}

- (void)resetPitch {
    _shownPitch = 0;
    SGSetPlayerPitch(0);
    SGRememberPlayerPitch();
    [_pitch setValue:0 animated:YES];
    [self showValues];
}

@end

#pragma mark - the panel

// A popover, so it takes the system's glass and closes on a tap outside it. On iPhone a popover becomes a
// sheet unless its delegate says otherwise.
@interface SGSpeedPitchPanel : UIViewController
@end

@implementation SGSpeedPitchPanel
- (void)loadView {
    SGSpeedPitchView *block = [SGSpeedPitchView new];
    block.panelOnly = YES;
    self.view = block;
}

// Below iOS 26 the popover's own blur gives way to the ⋯ menu's glass; the popover itself stays the system's, so
// its animation does too. The chrome is made on layout, after UIKit has put it in.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGPlayerStylePanel(self.view);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGPlayerStylePanel(self.view);
}
@end

UIViewController *SGPlayerSpeedPitchPanelController(void) {
    SGSpeedPitchPanel *panel = [SGSpeedPitchPanel new];
    panel.preferredContentSize = CGSizeMake(SGPanelWidth, SGPanelTop() + [(SGSpeedPitchView *)panel.view panelHeight]);
    return panel;
}

void SGPlayerShowSpeedPitchPanel(UIView *from) {
    SGPresentPopover(SGPlayerSpeedPitchPanelController(), from);
}

#pragma mark - the player's more button

@interface SGMoreTapWatcher : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SGMoreTapWatcher
- (void)tapped {
    sg_moreTappedAt = CACurrentMediaTime();
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

static void watchMoreButton(UIView *button) {
    if (!button || objc_getAssociatedObject(button, &kWatchedKey)) return;
    static SGMoreTapWatcher *watcher;
    if (!watcher) watcher = [SGMoreTapWatcher new];
    objc_setAssociatedObject(button, &kWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // A control (Spotify's ⋯ is an Encore button, a UIControl) is watched through its own events alone, from
    // the touch down on: a recognizer on it, even one that cancels and delays nothing, took part in its touches
    // (a ripple on the ⋯ on the phone).
    if ([button isKindOfClass:UIControl.class]) {
        // Touch down alone: a touch up after the ⋯ card has used the tap up would count a second time, for the
        // next sheet (the card's Sleep timer took the block that way on the phone).
        [(UIControl *)button addTarget:watcher action:@selector(tapped) forControlEvents:UIControlEventTouchDown];
        return;
    }
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:watcher action:@selector(tapped)];
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    tap.delegate = watcher;
    [button addGestureRecognizer:tap];
}

#pragma mark - the menu

static void logStructure(UIView *view, int depth, NSMutableString *out) {
    if (depth > 6 || out.length > 3000) return;
    [out appendFormat:@"\n%*s%@ %@", depth * 2, "", NSStringFromClass(view.class), NSStringFromCGRect(view.frame)];
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:UITableViewCell.class]) {
            [out appendFormat:@"\n%*scell %@", (depth + 1) * 2, "", NSStringFromCGRect(child.frame)];
            continue;
        }
        logStructure(child, depth + 1, out);
    }
}

static UITableView *findTable(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = findTable(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static BOOL isPlayerMenu(UIViewController *menu) {
    NSNumber *decided = objc_getAssociatedObject(menu, &kDecidedKey);
    if (decided) return decided.boolValue;
    // The tap is used up by the menu it opened, so a sheet that menu opens in turn is not taken for it.
    BOOL ours = sg_moreTappedAt && CACurrentMediaTime() - sg_moreTappedAt < kMenuAfterTap;
    if (ours) sg_moreTappedAt = 0;
    objc_setAssociatedObject(menu, &kDecidedKey, @(ours), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIViewController *presenter = menu.navigationController.presentingViewController ?: menu.presentingViewController;
    SGLog(@"speed and pitch: a context menu, %@ (tapped %d, presented by %@)", ours ? @"the player's" : @"not the player's", ours,
          presenter ? NSStringFromClass(presenter.class) : @"nothing");
    return ours;
}

void SGPlayerMenuMarkPlayers(void) {
    sg_moreTappedAt = CACurrentMediaTime();
}

BOOL SGPlayerMenuIsPlayers(UIViewController *menu) {
    return isPlayerMenu(menu);
}

#pragma mark - Spotify's rows

// The sheet keeps its spinner up until Spotify's rows are in, and they are in when every item factory
// has answered or run out of time: ContextMenuItemFactory holds a timer, and the timeout is the remote
// config's ios-feature-contextmenu-platform.timeout (SPTContextMenu_InternalImplProperties reads it
// between 1 and 60 s, 10 when the server says nothing). The block takes no part in that: it goes into
// the table's header once and stays, and a sheet that gets its rows seconds later shows them under it
// (harness/menu `loading`). So a menu that waits is timed from here, to tell a wait on Spotify's
// factories from a main thread kept busy: each check says how late it ran.
static NSInteger rowCount(UITableView *table) {
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    return rows;
}

static BOOL spinning(UIView *view, int depth) {
    if ([view isKindOfClass:UIActivityIndicatorView.class]) return ((UIActivityIndicatorView *)view).isAnimating && !view.isHidden && view.alpha > 0.01;
    if (depth > 6) return NO;
    for (UIView *child in view.subviews) {
        if (spinning(child, depth + 1)) return YES;
    }
    return NO;
}

// Once, when the rows are first seen, and said only when they were late.
static void noteRows(UIViewController *menu, UITableView *table) {
    NSNumber *shownAt = objc_getAssociatedObject(menu, &kShownAtKey);
    if (!shownAt || objc_getAssociatedObject(menu, &kRowsInKey) || !table || rowCount(table) == 0) return;
    objc_setAssociatedObject(menu, &kRowsInKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSTimeInterval after = CACurrentMediaTime() - shownAt.doubleValue;
    if (after > 0.5) SGLog(@"speed and pitch: Spotify's rows came in %.1f s after the menu appeared", after);
}

static void watchRows(UIViewController *menu) {
    if (objc_getAssociatedObject(menu, &kShownAtKey)) return;
    objc_setAssociatedObject(menu, &kShownAtKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UITableView *table = findTable(menu.view, 0);
    if (table && rowCount(table)) {
        objc_setAssociatedObject(menu, &kRowsInKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    __weak UIViewController *weakMenu = menu;
    for (NSNumber *wait in @[@2, @6, @15, @40]) {
        CFTimeInterval due = CACurrentMediaTime() + wait.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController *shown = weakMenu;
            if (!shown.viewIfLoaded.window || objc_getAssociatedObject(shown, &kRowsInKey)) return;
            UITableView *rows = findTable(shown.view, 0);
            noteRows(shown, rows);
            if (objc_getAssociatedObject(shown, &kRowsInKey)) return;
            SGLog(@"speed and pitch: no rows of Spotify's %@ s after the menu appeared (this check ran %.2f s late), spinner %@, table %.0fx%.0f holding %.0f",
                  wait, CACurrentMediaTime() - due, spinning(shown.view, 0) ? @"spinning" : @"not spinning",
                  rows.bounds.size.width, rows.bounds.size.height, rows.contentSize.height);
        });
    }
}

static void install(UIViewController *menu) {
    UIView *root = menu.viewIfLoaded;
    if (!root || !isPlayerMenu(menu)) return;
    // Shown as the system menu, whose own items are speed, pitch and reverb.
    if (SGPlayerMenuReplaced(menu)) return;
    UITableView *table = findTable(root, 0);
    SGSpeedPitchView *block = objc_getAssociatedObject(menu, &kBlockKey);
    if (!table) {
        static int logged;
        if (logged++ < 3) SGLog(@"speed and pitch: no table in %@, speed and pitch left out", NSStringFromClass(menu.class));
        return;
    }
    CGFloat width = table.bounds.size.width;
    if (width <= 0) return;
    if (!block) {
        static BOOL described;
        if (!described) {
            described = YES;
            NSMutableString *structure = [NSMutableString string];
            logStructure(root, 0, structure);
            SGLog(@"speed and pitch: table %@ header %@ footer %@, structure:%@", NSStringFromClass(table.class),
                  table.tableHeaderView ? NSStringFromClass(table.tableHeaderView.class) : @"none",
                  table.tableFooterView ? NSStringFromClass(table.tableFooterView.class) : @"none", structure);
        }
        BOOL headerFree = !table.tableHeaderView || table.tableHeaderView.bounds.size.height < 1;
        BOOL footerFree = !table.tableFooterView || table.tableFooterView.bounds.size.height < 1;
        if (!headerFree && !footerFree) {
            SGLog(@"speed and pitch: the table's header and footer are both Spotify's, speed and pitch left out");
            objc_setAssociatedObject(menu, &kDecidedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        sg_offersPiP = SGLyricsPiPAction() != nil;
        block = [[SGSpeedPitchView alloc] initWithFrame:CGRectZero];
        block.frame = CGRectMake(0, 0, width, [block heightOpen:sg_open]);
        block.table = table;
        block.inFooter = !headerFree;
        objc_setAssociatedObject(menu, &kBlockKey, block, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (block.inFooter) table.tableFooterView = block;
        else table.tableHeaderView = block;
        [table invalidateIntrinsicContentSize];
        return;
    }
    noteRows(menu, table);
    // Spotify replaced the view, or the table changed width: put it back at the table's width.
    UIView *placed = block.inFooter ? table.tableFooterView : table.tableHeaderView;
    if (placed != block) {
        static int logged;
        if (logged++ < 3) SGLog(@"speed and pitch: the table's %@ became %@, speed and pitch put back", block.inFooter ? @"footer" : @"header",
                                placed ? NSStringFromClass(placed.class) : @"nothing");
    }
    if (placed != block || fabs(block.frame.size.width - width) > 0.5) {
        block.frame = CGRectMake(0, block.frame.origin.y, width, [block heightOpen:sg_open]);
        if (block.inFooter) table.tableFooterView = block;
        else table.tableHeaderView = block;
        [table invalidateIntrinsicContentSize];
    }
}

// The player's header row: its more button found by its identifier and watched, under either look.
%hook _TtC20NowPlaying_ModesImpl18HeaderElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *row = ((UIViewController *)self).viewIfLoaded;
    static __weak UIView *watched;
    if (watched && [watched isDescendantOfView:row]) return;
    UIView *more = SGFirstView(row, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"Context menu"];
    });
    watchMoreButton(more);
    if (more) watched = more;
}
%end

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    install((UIViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SGSpeedPitchView *block = objc_getAssociatedObject(self, &kBlockKey);
    [block refresh];
    if (block) watchRows((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController", @"_TtC20NowPlaying_ModesImpl18HeaderElementsUnit"]);
}
