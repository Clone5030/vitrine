#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Onboarding.h"
#import "App/About/About.h"
#import "App/Pages.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/SponsorBlock/SGSponsorBlock.h"

static const CGFloat kMargin = 24;
static const CGFloat kCardRadius = 22;

#pragma mark - glass

// A view whose glass pane follows its bounds; the panes in SGGlass.m are laid out by their hosts.
@interface SGGlassView : UIView
@property (nonatomic) CGFloat radius;
@property (nonatomic) BOOL capsule;
@end

@implementation SGGlassView
static char kPaneKey;
- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *pane = SGGlassFor(self, &kPaneKey);
    pane.frame = self.bounds;
    SGShapeGlass(pane, self.radius, self.capsule);
}
@end

static UIFont *tourFont(CGFloat size, UIFontWeight weight) {
    return [UIFontMetrics.defaultMetrics scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
}

UIButton *SGOnboardingButton(NSString *title) {
    UIButtonConfiguration *config;
    if (@available(iOS 26.0, *)) config = [UIButtonConfiguration prominentGlassButtonConfiguration];
    else config = [UIButtonConfiguration filledButtonConfiguration];
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseBackgroundColor = SGGreen();
    config.baseForegroundColor = SGOnAccent();
    config.contentInsets = NSDirectionalEdgeInsetsMake(15, 20, 15, 20);
    config.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName: tourFont(17, UIFontWeightSemibold)}];
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}

#pragma mark - the choice

static UIStackView *cardRow(NSString *symbol, NSString *title, NSString *subtitle, UIView *accessory) {
    UIImageView *icon = SGSymbolView(symbol, 17, UIImageSymbolWeightSemibold, 36);
    icon.tintColor = UIColor.whiteColor;
    icon.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    icon.layer.cornerRadius = 10;
    icon.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *name = [UILabel new];
    name.text = title;
    name.font = tourFont(17, UIFontWeightSemibold);
    name.textColor = UIColor.whiteColor;
    name.numberOfLines = 0;
    UILabel *line = [UILabel new];
    line.text = subtitle;
    line.font = tourFont(13, UIFontWeightRegular);
    line.textColor = SGGrey();
    line.numberOfLines = 0;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[name, line]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:accessory ? @[icon, text, accessory] : @[icon, text]];
    row.alignment = accessory ? UIStackViewAlignmentCenter : UIStackViewAlignmentTop;
    row.spacing = 14;
    [text setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    [text setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh - 1 forAxis:UILayoutConstraintAxisHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:36],
        [icon.heightAnchor constraintEqualToConstant:36],
    ]];
    return row;
}

// A glass card of rows, in the look cards' shape, that only points somewhere: the tips at the end of the tour.
static UIView *tipsCard(NSArray<UIView *> *rows) {
    SGGlassView *card = [SGGlassView new];
    card.radius = kCardRadius;
    card.clipsToBounds = YES;
    card.layer.cornerRadius = kCardRadius;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:rows];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 16;
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:column];
    [NSLayoutConstraint activateConstraints:@[
        [column.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [column.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [column.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [column.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
    ]];
    return card;
}

// One of the two looks, as a glass card: symbol, name, a line on what it brings, and a check
// when it is the one picked. With an accessory instead, the card is a row for it (the ads switch).
@interface SGLookCard : UIControl
- (void)useSharedGlass;
- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title subtitle:(NSString *)subtitle;
- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title subtitle:(NSString *)subtitle accessory:(UIView *)accessory;
@end

@implementation SGLookCard {
    SGGlassView *_glass;
    UIImageView *_check;
    BOOL _sharedGlass;
}

- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title subtitle:(NSString *)subtitle {
    return [self initWithSymbol:symbol title:title subtitle:subtitle accessory:nil];
}

- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title subtitle:(NSString *)subtitle accessory:(UIView *)accessory {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    if (!accessory) _check = SGSymbolView(@"circle", 22, UIImageSymbolWeightRegular, 26);
    UIStackView *row = cardRow(symbol, title, subtitle, accessory ?: _check);
    row.userInteractionEnabled = NO;
    row.translatesAutoresizingMaskIntoConstraints = NO;

    _glass = [SGGlassView new];
    _glass.radius = kCardRadius;
    _glass.userInteractionEnabled = NO;
    _glass.translatesAutoresizingMaskIntoConstraints = NO;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = kCardRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderColor = SGAccentMark().CGColor;
    [self addSubview:_glass];
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [_glass.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_glass.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_glass.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_glass.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:16],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
    ]];
    // A card with the check is one element for VoiceOver, read as its name with the line under it as the hint;
    // a card with an accessory is set up by the page that owns the accessory.
    if (!accessory) {
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = title;
        self.accessibilityHint = subtitle;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)useSharedGlass {
    _sharedGlass = YES;
    _glass.hidden = YES;
    self.layer.cornerRadius = 0;
    self.layer.borderWidth = 0;
    self.clipsToBounds = NO;
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    _check.image = [UIImage systemImageNamed:selected ? @"checkmark.circle.fill" : @"circle"
                           withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular]];
    _check.tintColor = selected ? SGAccentMark() : SGGrey();
    self.layer.borderWidth = selected && !_sharedGlass ? 2 : 0;
    if (_check) self.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.6 : 1;
}

@end

#pragma mark - the logo

// Vitrine's icon in live glass: reeds of glass over a warm glow, the shop window of icons/Vitrine.png.
// The tour opens on it, each reed flying in and landing beside the last, before the page comes in
// under it. Glass shows and hides by its effect, never by an alpha (Redesigned/Kit/SGRGlass.h).
@interface SGTourLogo : UIView
// The state before the landing: the frame alone, no glass, no glow, the reeds out of place.
- (void)prepare;
// Plays the landing, then runs `landed` as the last reed starts to settle; under Reduce Motion the reeds
// and the glow fade in where they are.
- (void)landThen:(void (^)(void))landed;
@end

@implementation SGTourLogo {
    CAGradientLayer *_glow;
    UIView *_pane;
    NSArray<UIVisualEffectView *> *_reeds;
    NSArray<CAGradientLayer *> *_flutes;
}

static const NSUInteger kReeds = 5;

// Clear glass, the style for what sits over something bright, so the glow keeps its light through it.
static UIVisualEffect *reedEffect(void) {
    Class glass = NSClassFromString(@"UIGlassEffect");
    if ([glass respondsToSelector:@selector(effectWithStyle:)]) return [glass effectWithStyle:1];
    return SGGlassEffect();
}
static const CGFloat kLogoRadius = 22;

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Vitrine";
    self.accessibilityTraits = UIAccessibilityTraitImage;

    _pane = [UIView new];
    _pane.clipsToBounds = YES;
    _pane.layer.cornerRadius = kLogoRadius;
    _pane.layer.cornerCurve = kCACornerCurveContinuous;
    _pane.layer.borderWidth = 1;
    _pane.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
    [self addSubview:_pane];

    // The icon's palette: a light core going to Apple Music red, then violet, then the dark around it.
    _glow = [CAGradientLayer layer];
    _glow.type = kCAGradientLayerRadial;
    _glow.colors = @[(id)[UIColor colorWithRed:1 green:0.93 blue:0.9 alpha:1].CGColor,
                     (id)[UIColor colorWithRed:0.98 green:0.18 blue:0.28 alpha:1].CGColor,
                     (id)[UIColor colorWithRed:0.55 green:0.2 blue:0.85 alpha:1].CGColor,
                     (id)[UIColor colorWithRed:0.08 green:0.04 blue:0.1 alpha:1].CGColor];
    _glow.locations = @[@0, @0.35, @0.7, @1];
    _glow.startPoint = CGPointMake(0.45, 0.5);
    _glow.endPoint = CGPointMake(1.05, 1.1);
    [_pane.layer addSublayer:_glow];

    // Each reed is a flute: shade where its curve turns away on the right, a line of light on the left.
    NSMutableArray<UIVisualEffectView *> *reeds = [NSMutableArray array];
    NSMutableArray<CAGradientLayer *> *flutes = [NSMutableArray array];
    for (NSUInteger i = 0; i < kReeds; i++) {
        UIVisualEffectView *reed = [[UIVisualEffectView alloc] initWithEffect:reedEffect()];
        reed.userInteractionEnabled = NO;
        reed.clipsToBounds = YES;
        CAGradientLayer *flute = [CAGradientLayer layer];
        flute.startPoint = CGPointMake(0, 0.5);
        flute.endPoint = CGPointMake(1, 0.5);
        flute.colors = @[(id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.45].CGColor,
                         (id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor,
                         (id)[UIColor colorWithWhite:0 alpha:0.35].CGColor];
        flute.locations = @[@0.08, @0.16, @0.3, @0.6, @1];
        [reed.contentView.layer addSublayer:flute];
        [flutes addObject:flute];
        [_pane addSubview:reed];
        [reeds addObject:reed];
    }
    _reeds = reeds;
    _flutes = flutes;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _pane.frame = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glow.frame = _pane.bounds;
    CGFloat width = self.bounds.size.width / kReeds, height = self.bounds.size.height;
    for (NSUInteger i = 0; i < kReeds; i++) {
        UIVisualEffectView *reed = _reeds[i];
        // Frames are laid out under the identity transform the landing ends on.
        CGAffineTransform transform = reed.transform;
        reed.transform = CGAffineTransformIdentity;
        reed.frame = CGRectMake(i * width, 0, width, height);
        reed.transform = transform;
        _flutes[i].frame = reed.bounds;
    }
    [CATransaction commit];
}

- (void)prepare {
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    _glow.opacity = 0;
    for (NSUInteger i = 0; i < kReeds; i++) {
        _reeds[i].effect = nil;
        _reeds[i].contentView.alpha = 0;
        // Alternate reeds come from above and below, the middle one from furthest, so the pane closes
        // on itself rather than sliding in from one side.
        CGFloat from = (i % 2 ? -1 : 1) * (28 + 10 * (CGFloat)(2 - labs((long)i - 2)));
        if (!reduce) _reeds[i].transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, from), 0.94, 0.94);
    }
}

- (void)landThen:(void (^)(void))landed {
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();

    CABasicAnimation *glow = [CABasicAnimation animationWithKeyPath:@"opacity"];
    glow.fromValue = @0;
    glow.toValue = @1;
    glow.duration = 0.5;
    glow.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.23 :1 :0.32 :1];
    _glow.opacity = 1;
    [_glow addAnimation:glow forKey:@"in"];

    if (reduce) {
        [UIView animateWithDuration:0.3 animations:^{
            for (UIVisualEffectView *reed in self->_reeds) {
                reed.effect = reedEffect();
                reed.contentView.alpha = 1;
            }
        }];
        if (landed) landed();
        return;
    }
    // A landing has a little give: damping 0.8, the reeds 50 ms apart.
    const NSTimeInterval stagger = 0.05, flight = 0.55;
    for (NSUInteger i = 0; i < kReeds; i++) {
        UIVisualEffectView *reed = _reeds[i];
        UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:flight dampingRatio:0.8 animations:^{
            reed.transform = CGAffineTransformIdentity;
            reed.effect = reedEffect();
            reed.contentView.alpha = 1;
        }];
        [animator startAnimationAfterDelay:0.1 + i * stagger];
    }
    if (landed) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.1 + (kReeds - 1) * stagger + flight * 0.5) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), landed);
    }
}

@end

#pragma mark - the tour

// One page, the two choices worth making now under Vitrine's logo: the redesign or Spotify's own look, and
// Spotify without its ads. Everything else waits in Mod Settings; a card of pointers names what people miss there.
@interface SGOnboardingController : UIViewController
@end

static UIStackView *noteLine(UIImageView *icon, UILabel *text) {
    text.font = tourFont(13, UIFontWeightRegular);
    text.textColor = SGGrey();
    text.numberOfLines = 0;
    [text setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [text setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text]];
    line.alignment = UIStackViewAlignmentTop;
    line.spacing = 10;
    return line;
}

// The three switches at the top of the Premium, ads & privacy page, which the No ads card sets together.
static NSArray<NSString *> *adKeys(void) {
    return @[SGKeyHideAds, SGKeyHideUpsells, SGKeyFakePremium];
}

static BOOL adFree(void) {
    for (NSString *key in adKeys()) if (!SGHidden(key)) return NO;
    return YES;
}

@implementation SGOnboardingController {
    SGTourLogo *_logo;
    SGLookCard *_redesigned, *_legacy, *_adsCard, *_sponsorBlockCard, *_legacyGlassCard;
    UISwitch *_ads, *_sponsorBlock, *_legacyGlass;
    UIView *_legacyGlassRow;
    SGGlassView *_redesignGroupGlass;
    UIStackView *_column;
    UIView *_splitTip;   // the redesign's; the lyrics tip's line changes with the look too
    UILabel *_lyricsTip;
    UIView *_note;
    UIImageView *_noteIcon;
    UILabel *_noteText;
    UIButton *_report;
    UIButton *_primary;
    UIButton *_leave;   // Skip on the first run, Close on a replay
    NSArray<UIView *> *_page;   // what comes in under the logo, in order
    BOOL _landed;
}

- (instancetype)init {
    if (!(self = [super initWithNibName:nil bundle:nil])) return nil;
    self.modalPresentationStyle = UIModalPresentationOverFullScreen;
    self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    // Its text is white, and the glass under it would take the system's appearance, light in light mode.
    SGPresentDark(self);
    return self;
}

// Under the cards: what the picked look leaves out, or below iOS 26 what the redesign risks there.
- (UIView *)noteView {
    _noteIcon = SGSymbolView(@"info.circle.fill", 15, UIImageSymbolWeightSemibold, 22);
    _noteText = [UILabel new];
    UIStackView *line = noteLine(_noteIcon, _noteText);

    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.contentInsets = NSDirectionalEdgeInsetsMake(4, 32, 4, 0);
    config.baseForegroundColor = SGAccentMark();
    config.attributedTitle = [[NSAttributedString alloc] initWithString:SGL(@"Report a bug") attributes:@{NSFontAttributeName: tourFont(13, UIFontWeightSemibold)}];
    _report = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *action) {
        SGOpenURL([SGRepoURL stringByAppendingString:@"/issues"]);
    }]];
    _report.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;

    UIStackView *note = [[UIStackView alloc] initWithArrangedSubviews:@[line, _report]];
    note.axis = UILayoutConstraintAxisVertical;
    note.alignment = UIStackViewAlignmentFill;
    note.spacing = 2;
    note.layoutMargins = UIEdgeInsetsMake(4, 4, 0, 4);
    note.layoutMarginsRelativeArrangement = YES;
    return note;
}

// The redesign is the look Vitrine is built around, so picking it needs no note on iOS 26. Legacy is
// told what it goes without; below 26 the redesign is told it is untested, with the way to report it.
- (void)updateNote {
    BOOL untested = _redesigned.selected && !SGRedesignAvailable();
    if (untested) {
        _noteIcon.image = [UIImage systemImageNamed:@"exclamationmark.triangle.fill"];
        _noteIcon.tintColor = UIColor.systemYellowColor;
        _noteText.text = SGRedesignUntestedWarning();
    } else {
        _noteIcon.image = [UIImage systemImageNamed:@"info.circle.fill"];
        _noteIcon.tintColor = SGGrey();
        _noteText.text = SGL(@"Apple Music style lyrics, the redesigned player and the glass tab bar come with the redesign only.");
    }
    _report.hidden = !untested || !SGRepoURL;
    _note.hidden = _redesigned.selected && !untested;
    // The ads card stands apart from the look's cards and its note, whichever of those comes last.
    [_column setCustomSpacing:_note.hidden ? 32 : 12 afterView:_legacy];
    // The tips of the picked look: Split Tabs is the redesign's bar's, and the lyrics preview the redesign's page's.
    _splitTip.hidden = !_redesigned.selected;
    _lyricsTip.text = [SGL(_redesigned.selected ? @"A live preview of the look, the sources in order, and lyrics even where Spotify has none."
                                                 : @"The sources in order, and lyrics even where Spotify has none.")
                       stringByAppendingString:[@"\n" stringByAppendingString:settingsPath(@[@"Lyrics"])]];
}

// "Vitrine settings > Page > Row", in the app language.
static NSString *settingsPath(NSArray<NSString *> *names) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:SGL(@"Vitrine settings")];
    for (NSString *name in names) [parts addObject:SGL(name)];
    return [parts componentsJoinedByString:@" > "];
}

// What people miss in Mod Settings, as pointers only: the tour has no way into a page but holding Home.
- (UIView *)tipsView {
    UIStackView *split = cardRow(@"rectangle.split.2x1", SGL(@"Split tabs"),
                                 [NSString stringWithFormat:@"%@\n%@", SGL(@"Any tab, Queue for one, on a bar of its own at the trailing end."),
                                                            settingsPath(@[@"Tab bar & mini player", @"Split tabs"])], nil);
    _splitTip = split;
    UIStackView *lyrics = cardRow(@"quote.bubble", SGL(@"Lyrics"), @"", nil);
    // The row's text stack is its last arranged view, the gray line that stack's; updateNote writes the look's.
    _lyricsTip = (UILabel *)((UIStackView *)lyrics.arrangedSubviews.lastObject).arrangedSubviews.lastObject;
    BOOL liveActivity = NO;
    if (@available(iOS 17.0, *)) liveActivity = YES;
    NSString *gestures = SGL(liveActivity ? @"Nod twice or shake your head to control the music, with a chime; and the track on the lock screen. Either look."
                                          : @"Nod twice or shake your head to control the music, with a chime. Either look.");
    NSString *where = settingsPath(@[@"AirPods gestures"]);
    if (liveActivity) where = [where stringByAppendingFormat:@", %@", SGL(@"Live Activity")];
    UIStackView *airPods = cardRow(@"airpodspro", liveActivity ? [NSString stringWithFormat:@"%@, %@", SGL(@"AirPods gestures"), SGL(@"Live Activity")] : SGL(@"AirPods gestures"),
                                   [NSString stringWithFormat:@"%@\n%@", gestures, where], nil);
    return tipsCard(@[split, lyrics, airPods]);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.85];

    _logo = [SGTourLogo new];
    _logo.translatesAutoresizingMaskIntoConstraints = NO;
    // The column stretches its children to its width; the logo keeps its square inside a strip.
    UIView *strip = [UIView new];
    [strip addSubview:_logo];

    BOOL glass = SGRedesignAvailable();
    UILabel *heading = [UILabel new];
    heading.text = SGL(@"Pick your look.");
    heading.font = tourFont(30, UIFontWeightBold);
    heading.textColor = UIColor.whiteColor;
    heading.numberOfLines = 0;

    NSString *redesign = glass ? SGL(@"Looks like Apple Music. Better lyrics, Live Activity.")
                               : [NSString stringWithFormat:SGL(@"Looks like Apple Music. Untested on iOS %@."), UIDevice.currentDevice.systemVersion];
    _redesigned = [[SGLookCard alloc] initWithSymbol:@"sparkles" title:SGL(@"Redesigned") subtitle:redesign];
    _legacy = [[SGLookCard alloc] initWithSymbol:@"slider.horizontal.3" title:SGL(@"Spotify's look") subtitle:SGL(@"More options, still looks like Spotify.")];
    for (SGLookCard *card in @[_redesigned, _legacy]) [card addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
    // The first launch offers the redesign where it is at home; below iOS 26 it waits to be asked for.
    // The tour again from the About page shows the stored look.
    BOOL redesigned = SGFlag(SGKeyOnboardingSeen, NO) ? SGRedesignedUIStored() : glass;
    _redesigned.selected = redesigned;
    _legacy.selected = !redesigned;
    _note = [self noteView];
    // The material is a choice only on older systems. Keep the pending
    // switch value when switching between looks; commit it on Finish only.
    if (!glass) {
        BOOL supported = SGLegacyGlassAvailable();
        _legacyGlass = [UISwitch new];
        _legacyGlass.onTintColor = SGAccentFill();
        // On a replay the switch shows what is stored (off unless set), so Finish changes nothing by itself.
        _legacyGlass.on = supported && SGFlag(SGKeyLegacyGlass, !SGFlag(SGKeyOnboardingSeen, NO));
        _legacyGlass.enabled = supported;
        NSString *subtitle = supported ? SGL(@"Liquid Glass styling on older iOS versions.") : SGL(@"Unavailable on this device. Plain blur will be used.");
        _legacyGlassCard = [[SGLookCard alloc] initWithSymbol:@"drop.fill" title:SGL(@"Liquid Glass") subtitle:subtitle accessory:_legacyGlass];
        _legacyGlassCard.isAccessibilityElement = YES;
        _legacyGlassCard.accessibilityLabel = SGL(@"Liquid Glass");
        _legacyGlassCard.accessibilityHint = subtitle;
        _legacyGlassCard.accessibilityValue = SGL(_legacyGlass.on ? @"On" : @"Off");
        _legacyGlassCard.enabled = supported;
        if (@available(iOS 17.0, *)) _legacyGlassCard.accessibilityTraits = UIAccessibilityTraitToggleButton;
        else _legacyGlassCard.accessibilityTraits = UIAccessibilityTraitButton;
        if (!supported) _legacyGlassCard.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
        [_legacyGlassCard addTarget:self action:@selector(toggleLegacyGlass) forControlEvents:UIControlEventTouchUpInside];
        // Hide the wrapper rather than the card: the stack's zero-height
        // constraint must not fight the card's required icon/insets.
        _legacyGlassRow = [UIView new];
        _legacyGlassRow.clipsToBounds = YES;
        _legacyGlassCard.translatesAutoresizingMaskIntoConstraints = NO;
        [_legacyGlassRow addSubview:_legacyGlassCard];
        NSLayoutConstraint *bottom = [_legacyGlassCard.bottomAnchor constraintEqualToAnchor:_legacyGlassRow.bottomAnchor];
        bottom.priority = UILayoutPriorityRequired - 1;
        [NSLayoutConstraint activateConstraints:@[
            [_legacyGlassCard.topAnchor constraintEqualToAnchor:_legacyGlassRow.topAnchor],
            [_legacyGlassCard.leadingAnchor constraintEqualToAnchor:_legacyGlassRow.leadingAnchor],
            [_legacyGlassCard.trailingAnchor constraintEqualToAnchor:_legacyGlassRow.trailingAnchor], bottom
        ]];
        _legacyGlassRow.hidden = !redesigned;
        _legacyGlassRow.alpha = redesigned ? 1 : 0;
    }

    // Spotify without its ads: one switch for Hide ads, Hide upsells and Spoof Premium. Off leaves each as it
    // is; the tour again shows on only while all three are.
    _ads = [UISwitch new];
    _ads.onTintColor = SGAccentFill();
    _ads.on = adFree();
    _adsCard = [[SGLookCard alloc] initWithSymbol:@"speaker.slash" title:SGL(@"No ads")
                                         subtitle:SGL(@"No ads, no Premium offers, and Premium spoofed.") accessory:_ads];
    [_adsCard addTarget:self action:@selector(toggleAds) forControlEvents:UIControlEventTouchUpInside];
    _adsCard.isAccessibilityElement = YES;
    _adsCard.accessibilityLabel = SGL(@"No ads");
    _adsCard.accessibilityHint = SGL(@"No ads, no Premium offers, and Premium spoofed.");
    _adsCard.accessibilityValue = SGL(_ads.on ? @"On" : @"Off");
    if (@available(iOS 17.0, *)) _adsCard.accessibilityTraits = UIAccessibilityTraitToggleButton;
    else _adsCard.accessibilityTraits = UIAccessibilityTraitButton;
    UILabel *adsText = [UILabel new];
    adsText.text = SGL(@"Three switches of Premium, ads & privacy, applied at the restart; off leaves each as it is. Spoof Premium is "
                   @"untested and can end in a forced logout; a Premium account gains nothing from it. Offline, audio quality and "
                   @"sessions stay the server's.");
    UIStackView *adsNote = noteLine(SGSymbolView(@"info.circle.fill", 15, UIImageSymbolWeightSemibold, 22), adsText);
    adsNote.arrangedSubviews.firstObject.tintColor = SGGrey();
    adsNote.layoutMargins = UIEdgeInsetsMake(4, 4, 0, 4);
    adsNote.layoutMarginsRelativeArrangement = YES;

    _sponsorBlock = [UISwitch new];
    _sponsorBlock.onTintColor = SGAccentFill();
    _sponsorBlock.on = SGHidden(SGKeySponsorBlockEnabled);
    _sponsorBlockCard = [[SGLookCard alloc] initWithSymbol:@"shield.lefthalf.filled" title:SGL(@"SponsorBlock")
                                                  subtitle:SGL(@"Skip sponsored segments and filler in podcasts.") accessory:_sponsorBlock];
    [_sponsorBlockCard addTarget:self action:@selector(toggleSponsorBlock) forControlEvents:UIControlEventTouchUpInside];
    _sponsorBlockCard.isAccessibilityElement = YES;
    _sponsorBlockCard.accessibilityLabel = @"SponsorBlock";
    _sponsorBlockCard.accessibilityHint = SGL(@"Skip sponsored segments and filler in podcasts.");
    _sponsorBlockCard.accessibilityValue = SGL(_sponsorBlock.on ? @"On" : @"Off");
    if (@available(iOS 17.0, *)) _sponsorBlockCard.accessibilityTraits = UIAccessibilityTraitToggleButton;
    else _sponsorBlockCard.accessibilityTraits = UIAccessibilityTraitButton;
    UILabel *sponsorBlockText = [UILabel new];
    sponsorBlockText.text = SGL(@"Skips segments submitted by listeners to sponsor.ajay.app, with an Undo banner after each skip. "
                            @"Newer or less common episodes may not be marked yet. "
                            @"Categories and behavior live in Vitrine settings > Podcasts.");
    UIStackView *sponsorBlockNote = noteLine(SGSymbolView(@"info.circle.fill", 15, UIImageSymbolWeightSemibold, 22), sponsorBlockText);
    sponsorBlockNote.arrangedSubviews.firstObject.tintColor = SGGrey();
    sponsorBlockNote.layoutMargins = UIEdgeInsetsMake(4, 4, 0, 4);
    sponsorBlockNote.layoutMarginsRelativeArrangement = YES;

    UILabel *tipsHeading = [UILabel new];
    tipsHeading.text = SGL(@"Easy to miss");
    tipsHeading.font = tourFont(17, UIFontWeightSemibold);
    tipsHeading.textColor = UIColor.whiteColor;
    tipsHeading.numberOfLines = 0;
    UIView *tips = [self tipsView];

    UIView *redesignGroup = _redesigned;
    if (_legacyGlassRow) {
        UIStackView *group = [[UIStackView alloc] initWithArrangedSubviews:@[_redesigned, _legacyGlassRow]];
        group.axis = UILayoutConstraintAxisVertical;
        group.spacing = 0;
        // One outer glass pane and border; neither of its interactive rows
        // draws a second rounded rectangle at the shared seam.
        [_redesigned useSharedGlass];
        [_legacyGlassCard useSharedGlass];
        _redesignGroupGlass = [SGGlassView new];
        _redesignGroupGlass.radius = kCardRadius;
        _redesignGroupGlass.clipsToBounds = YES;
        _redesignGroupGlass.layer.cornerRadius = kCardRadius;
        _redesignGroupGlass.layer.cornerCurve = kCACornerCurveContinuous;
        _redesignGroupGlass.layer.borderColor = SGAccentMark().CGColor;
        _redesignGroupGlass.layer.borderWidth = redesigned ? 2 : 0;
        group.translatesAutoresizingMaskIntoConstraints = NO;
        [_redesignGroupGlass addSubview:group];
        [NSLayoutConstraint activateConstraints:@[
            [group.leadingAnchor constraintEqualToAnchor:_redesignGroupGlass.leadingAnchor],
            [group.trailingAnchor constraintEqualToAnchor:_redesignGroupGlass.trailingAnchor],
            [group.topAnchor constraintEqualToAnchor:_redesignGroupGlass.topAnchor],
            [group.bottomAnchor constraintEqualToAnchor:_redesignGroupGlass.bottomAnchor]
        ]];
        redesignGroup = _redesignGroupGlass;
    }
    _column = [[UIStackView alloc] initWithArrangedSubviews:@[strip, heading, redesignGroup, _legacy, _note, _adsCard, adsNote, _sponsorBlockCard, sponsorBlockNote, tipsHeading, tips]];
    UIStackView *column = _column;
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 12;
    [column setCustomSpacing:28 afterView:strip];
    [column setCustomSpacing:24 afterView:heading];
    [column setCustomSpacing:32 afterView:_note];
    [column setCustomSpacing:16 afterView:adsNote];
    [column setCustomSpacing:32 afterView:sponsorBlockNote];
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [self updateNote];

    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:column];
    [self.view addSubview:scroll];

    _primary = SGOnboardingButton(SGL(@"Start listening"));
    [_primary addTarget:self action:@selector(finish) forControlEvents:UIControlEventTouchUpInside];
    UILabel *footer = [UILabel new];
    footer.text = SGL(@"Hold Home to open settings.");
    footer.font = tourFont(13, UIFontWeightRegular);
    footer.textColor = SGGrey();
    footer.textAlignment = NSTextAlignmentCenter;
    footer.numberOfLines = 0;
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_primary];
    [self.view addSubview:footer];

    // Onboarding can always be left: nothing on the page is applied, so no restart. Over the scroll view's top
    // inset, in glass, so what scrolls under it stays legible.
    UIButtonConfiguration *leave;
    if (@available(iOS 26.0, *)) leave = [UIButtonConfiguration glassButtonConfiguration];
    else leave = [UIButtonConfiguration grayButtonConfiguration];
    leave.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    leave.baseForegroundColor = UIColor.whiteColor;
    leave.contentInsets = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
    leave.attributedTitle = [[NSAttributedString alloc] initWithString:SGL(SGFlag(SGKeyOnboardingSeen, NO) ? @"Close" : @"Skip")
                                                            attributes:@{NSFontAttributeName: tourFont(15, UIFontWeightSemibold)}];
    _leave = [UIButton buttonWithConfiguration:leave primaryAction:nil];
    [_leave addTarget:self action:@selector(leaveTour) forControlEvents:UIControlEventTouchUpInside];
    _leave.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_leave];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *frame = scroll.frameLayoutGuide, *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_primary.topAnchor constant:-12],
        [column.topAnchor constraintEqualToAnchor:content.topAnchor constant:48],
        [column.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [column.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:kMargin],
        [column.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-kMargin],
        [column.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-2 * kMargin],
        [_logo.leadingAnchor constraintEqualToAnchor:strip.leadingAnchor],
        [_logo.topAnchor constraintEqualToAnchor:strip.topAnchor],
        [_logo.bottomAnchor constraintEqualToAnchor:strip.bottomAnchor],
        [_logo.widthAnchor constraintEqualToConstant:88],
        [_logo.heightAnchor constraintEqualToConstant:88],
        [_primary.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:kMargin],
        [_primary.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-kMargin],
        [_primary.bottomAnchor constraintEqualToAnchor:footer.topAnchor constant:-12],
        [footer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:kMargin],
        [footer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-kMargin],
        [footer.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [_leave.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
        [_leave.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_leave.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    [self refresh];

    // The tour opens on the logo alone; the page waits under it until the reeds land.
    _page = @[heading, redesignGroup, _legacy, _note, _adsCard, adsNote, _sponsorBlockCard, sponsorBlockNote, tipsHeading, tips, _primary, footer];
    [_logo prepare];
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    for (UIView *view in _page) {
        view.alpha = 0;
        if (!reduce) view.transform = CGAffineTransformMakeTranslation(0, 16);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_landed) return;
    _landed = YES;
    NSArray<UIView *> *page = _page;
    [_logo landThen:^{
        // A strong ease out, critically damped, 40 ms between the parts. Under Reduce Motion the page
        // only fades, as nothing was moved out of place.
        for (NSUInteger i = 0; i < page.count; i++) {
            UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.45 dampingRatio:1 animations:^{
                page[i].alpha = 1;
                page[i].transform = CGAffineTransformIdentity;
            }];
            [animator startAnimationAfterDelay:i * 0.04];
        }
    }];
}

// Stores only that the tour was seen.
- (void)leaveTour {
    SGSetEnabled(SGKeyOnboardingSeen, YES);
    [self dismissViewControllerAnimated:YES completion:^{ SGShowSigningFixIfPending(); }];
}

- (BOOL)accessibilityPerformEscape {
    [self leaveTour];
    return YES;
}

- (void)picked:(SGLookCard *)card {
    // A stack counts each `hidden` its rows are given in an animation, the same one again too, so after a few taps on the
    // picked card the other's did not show its note.
    if (card.selected) return;
    _redesigned.selected = card == _redesigned;
    _legacy.selected = card == _legacy;
    [self.view layoutIfNeeded];
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.25 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self->_redesignGroupGlass.layer.borderWidth = self->_redesigned.selected ? 2 : 0;
        self->_legacyGlassRow.hidden = !self->_redesigned.selected;
        self->_legacyGlassRow.alpha = self->_redesigned.selected ? 1 : 0;
        [self updateNote];
        self->_note.alpha = self->_note.hidden ? 0 : 1;
        [self.view layoutIfNeeded];
    } completion:nil];
    [self refresh];
}

- (void)toggleLegacyGlass {
    if (!_legacyGlass.enabled || !_redesigned.selected) return;
    [_legacyGlass setOn:!_legacyGlass.on animated:YES];
    _legacyGlassCard.accessibilityValue = SGL(_legacyGlass.on ? @"On" : @"Off");
    [self refresh];
}

- (void)toggleAds {
    [_ads setOn:!_ads.on animated:YES];
    _adsCard.accessibilityValue = SGL(_ads.on ? @"On" : @"Off");
    [self refresh];
}

- (void)toggleSponsorBlock {
    [_sponsorBlock setOn:!_sponsorBlock.on animated:YES];
    _sponsorBlockCard.accessibilityValue = SGL(_sponsorBlock.on ? @"On" : @"Off");
    [self refresh];
}

// The look and the ad switches are read at launch, so a choice that differs from the running one ends the
// tour in a restart.
- (BOOL)needsRestart {
    BOOL glassChanged = _redesigned.selected && _legacyGlass.enabled && _legacyGlass.on != SGUseLegacyGlass();
    return _redesigned.selected != SGRedesignedUI() || glassChanged || (_ads.on && !adFree());
}

- (void)refresh {
    UIButtonConfiguration *config = _primary.configuration;
    NSString *title = SGL(self.needsRestart ? @"Restart Spotify" : @"Start listening");
    config.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName: tourFont(17, UIFontWeightSemibold)}];
    _primary.configuration = config;
}

// Below iOS 26 the note above the button has said what the redesign risks there, so picking it and
// going on is the warning accepted (SGSetRedesignedUI stores that).
- (void)finish {
    BOOL restart = self.needsRestart;
    SGSetEnabled(SGKeyOnboardingSeen, YES);
    SGSetRedesignedUI(_redesigned.selected);
    if (_redesigned.selected && _legacyGlass.enabled) SGSetEnabled(SGKeyLegacyGlass, _legacyGlass.on);
    if (_ads.on) for (NSString *key in adKeys()) SGSetEnabled(key, YES);
    if (_sponsorBlock.on != SGHidden(SGKeySponsorBlockEnabled)) {
        SGSetEnabled(SGKeySponsorBlockEnabled, _sponsorBlock.on);
        SGSponsorBlockPreferencesDidChange();
    }
    if (restart) {
        SGRestartSpotify();
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{ SGShowSigningFixIfPending(); }];
}

@end

#pragma mark - entry

static __weak SGOnboardingController *sg_tour;

BOOL SGOnboardingShowing(void) {
    return sg_tour != nil || SGWhatsNewShowing();
}

void SGShowOnboarding(void) {
    if (sg_tour) return;
    UIViewController *top = SGTopController();
    // Presenting from an alert lands nowhere; the tour waits for it to go.
    if (!top || SGIsAlertController(top)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ SGShowOnboarding(); });
        return;
    }
    SGOnboardingController *tour = [SGOnboardingController new];
    sg_tour = tour;
    SGPresentDark(tour);
    [top presentViewController:tour animated:YES completion:nil];
}
