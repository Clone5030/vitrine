#import "SGModelPicker.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"

void SGModelAsk(NSString *title, NSString *message, NSString *action, BOOL destructive, void (^then)(void)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:action style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { then(); }]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

static UIColor *hairline(void) { return [UIColor colorWithWhite:1 alpha:0.12]; }
static UIColor *emptyTrack(void) { return [UIColor colorWithWhite:1 alpha:0.16]; }

static UILabel *label(UIColor *color) {
    UILabel *label = [UILabel new];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

static UIStackView *stack(UILayoutConstraintAxis axis, CGFloat spacing, NSArray<UIView *> *views) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    return stack;
}

static UIView *separator(void) {
    UIView *line = [UIView new];
    line.backgroundColor = hairline();
    [line.heightAnchor constraintEqualToConstant:1 / UIScreen.mainScreen.scale].active = YES;
    return line;
}

@implementation SGModelPicker {
    void (^_changed)(void);
    UISegmentedControl *_models;
    NSString *_name;
    UIFont *_titleFont;         // the segments'
    UILabel *_summary, *_quality, *_word, *_status;
    UIStackView *_qualityTitle, *_footer;
    UIView *_meter, *_removeLine, *_othersLine;
    NSArray<UIView *> *_pips;
    UIProgressView *_progress;
    UIButton *_button, *_remove, *_others;
    NSArray *_shown, *_shape;   // what the card last showed, and what of it sets its height
}

- (instancetype)initWithStore:(SGModelStore *)store titles:(NSArray<NSString *> *)titles name:(NSString *)name changed:(void (^)(void))changed {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) return nil;
    _store = store;
    _name = SGL(name);
    _changed = [changed copy];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];

    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (NSString *title in titles) [items addObject:SGL(title)];
    _models = [[UISegmentedControl alloc] initWithItems:items];
    _models.apportionsSegmentWidthsByContent = YES;
    _models.accessibilityLabel = _name;
    [_models addTarget:self action:@selector(chose) forControlEvents:UIControlEventValueChanged];
    [_models.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    _summary = label(UIColor.whiteColor);
    _quality = label(UIColor.whiteColor);
    _quality.text = self.meterTitle;
    _word = label(SGGrey());
    _qualityTitle = stack(UILayoutConstraintAxisHorizontal, 8, @[_quality, _word]);
    [_word setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_word setContentCompressionResistancePriority:UILayoutPriorityRequired - 1 forAxis:UILayoutConstraintAxisHorizontal];
    _pips = @[[UIView new], [UIView new], [UIView new]];
    for (UIView *pip in _pips) {
        pip.layer.cornerRadius = 3;
        [pip.heightAnchor constraintEqualToConstant:6].active = YES;
    }
    UIStackView *pips = stack(UILayoutConstraintAxisHorizontal, 4, _pips);
    pips.distribution = UIStackViewDistributionFillEqually;
    _meter = stack(UILayoutConstraintAxisVertical, 8, @[_qualityTitle, pips]);
    _meter.isAccessibilityElement = YES;
    _meter.accessibilityLabel = self.meterTitle;
    _meter.hidden = !self.meterTitle;

    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.trackTintColor = emptyTrack();
    _progress.accessibilityLabel = _name;

    _status = label(SGGrey());
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    [_button addTarget:self action:@selector(modelTapped) forControlEvents:UIControlEventTouchUpInside];
    [_button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_button setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_button setContentCompressionResistancePriority:UILayoutPriorityRequired - 1 forAxis:UILayoutConstraintAxisHorizontal];
    _footer = stack(UILayoutConstraintAxisHorizontal, 8, @[_status, _button]);

    _removeLine = separator();
    _othersLine = separator();
    _remove = [self redButton:@selector(removeTapped)];
    _others = [self redButton:@selector(removeOthersTapped)];

    UIStackView *card = stack(UILayoutConstraintAxisVertical, 12, @[_summary, _meter, _progress, _footer, _removeLine, _remove, _othersLine, _others]);
    card.layoutMarginsRelativeArrangement = YES;
    card.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 16, 12, 16);
    // The separators sit against the 44pt buttons under them.
    [card setCustomSpacing:4 afterView:_removeLine];
    [card setCustomSpacing:4 afterView:_remove];
    [card setCustomSpacing:4 afterView:_othersLine];
    UIView *back = [UIView new];
    back.backgroundColor = SGCardBackground();
    // The radius of the page's other cards.
    back.layer.cornerRadius = 26;
    back.layer.cornerCurve = kCACornerCurveContinuous;
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [card insertSubview:back atIndex:0];

    UIStackView *all = stack(UILayoutConstraintAxisVertical, 8, @[_models, card]);
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:all];
    // Under the table's own height for the cell until it has measured it.
    NSLayoutConstraint *bottom = [all.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor];
    bottom.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [all.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
        [all.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
        bottom,
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:store.notification object:nil];
    return self;
}

// A button knows that its title wraps only once it has been laid out at its width, and the row is measured before that.
- (CGSize)systemLayoutSizeFittingSize:(CGSize)size withHorizontalFittingPriority:(UILayoutPriority)horizontal verticalFittingPriority:(UILayoutPriority)vertical {
    if (self.bounds.size.width != size.width) self.bounds = CGRectMake(0, 0, size.width, self.bounds.size.height);
    [self layoutIfNeeded];
    return [super systemLayoutSizeFittingSize:size withHorizontalFittingPriority:horizontal verticalFittingPriority:vertical];
}

- (UIButton *)redButton:(SEL)action {
    // A configuration, so a title that wraps makes the button taller.
    UIButtonConfiguration *look = [UIButtonConfiguration plainButtonConfiguration];
    look.baseForegroundColor = SGRed();
    look.contentInsets = NSDirectionalEdgeInsetsMake(10, 0, 10, 0);
    // With no side inset, the rounded background would cut the corners of the first and last lines' glyphs.
    look.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    look.background.cornerRadius = 0;
    UIButton *button = [UIButton buttonWithConfiguration:look primaryAction:nil];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

- (void)changed {
    if (self.window) [self refresh];
}

// The line under the size, localized; nothing where the button says it.
- (NSString *)valueIn:(SGModelState)state {
    if (self.missing) return SGL(@"Unavailable");
    BOOL update = self.update;
    switch (state) {
        case SGModelDownloading:
            if (_store.checking) return SGL(@"Checking…");
            if (_store.waiting) return SGL(_store.overCellular ? @"Waiting for the network" : @"Waiting for Wi-Fi");
            return [NSString stringWithFormat:@"%.0f%%", _store.progress * 100];
        case SGModelReady: return @"";
        case SGModelMissing:
            if (_store.error) return SGL(update ? @"Update failed, try again" : @"Failed, try again");
            if (_store.pausedBytes) {
                return [NSString stringWithFormat:SGL(update ? @"Update paused · %@ of %@" : @"Paused · %@ of %@"), SGModelBytes(_store.pausedBytes), _store.downloadText];
            }
            if (self.partly) return self.partly;
            return [NSString stringWithFormat:SGL(@"Update available · %@"), _store.sizeText];
    }
}

- (void)refresh {
    NSInteger model = _store.chosen;
    SGModelState state = _store.state;
    BOOL update = self.update, supported = !self.missing;
    long long paused = _store.pausedBytes, others = _store.otherBytes;
    BOOL failed = state == SGModelMissing && _store.error != nil;
    BOOL removable = _store.state == SGModelReady || update || paused > 0;

    // A download that brings a part of the choice says that part's size.
    NSString *size = state == SGModelDownloading ? _store.downloadText : _store.sizeText, *status = size;
    BOOL plain = supported && (state == SGModelReady || (state == SGModelMissing && !failed && !paused && !update && !self.partly));
    if (!plain) {
        NSString *value = [self valueIn:state];
        status = [value containsString:size] ? value : [NSString stringWithFormat:@"%@\n%@", size, value];
    }

    NSString *title, *symbol;
    if (state == SGModelReady) {
        title = @"Downloaded";
        symbol = @"checkmark";
    } else if (state == SGModelDownloading) {
        BOOL cellular = _store.waiting && !_store.overCellular;
        title = cellular ? @"Use cellular" : @"Pause";
        symbol = cellular ? @"antenna.radiowaves.left.and.right" : @"pause.fill";
    } else {
        title = paused ? @"Resume" : update ? @"Update" : @"Download";
        symbol = @"arrow.down";
    }
    float progress = state == SGModelDownloading ? (float)_store.progress : 0;
    UIFont *font = SGTitleFont();
    BOOL large = SGAccessibilityTextSize();

    NSArray *shown = @[@(model), @(state), status, title, @(failed), @(removable), @(others), @(progress), font, @(large)];
    if ([shown isEqualToArray:_shown]) return;
    _shown = shown;
    // Not the percentage: a running download does not measure the row again.
    NSArray *shape = @[@(model), @(state), title, @(removable), @(others > 0), @([status componentsSeparatedByString:@"\n"].count)];
    BOOL resize = _shape && ![shape isEqualToArray:_shape];
    _shape = shape;

    _models.selectedSegmentIndex = model >= 0 && model < _models.numberOfSegments ? model : -1;
    [self fitTitles];

    _summary.text = [self summaryOf:model];
    NSInteger steps = [self stepsOf:model];
    _word.text = [self wordOf:model];
    _meter.accessibilityValue = _word.text;
    [_pips enumerateObjectsUsingBlock:^(UIView *pip, NSUInteger i, BOOL *stop) {
        pip.backgroundColor = (NSInteger)i < steps ? SGGreen() : emptyTrack();
    }];

    for (UILabel *each in @[_summary, _quality, _word]) each.font = font;
    _status.font = SGSubtitleFont();
    _status.text = status;
    _status.textColor = failed ? SGRed() : SGGrey();
    // At the accessibility sizes the word goes under its title and the button under the size.
    _qualityTitle.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    _footer.axis = large ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    _footer.alignment = large ? UIStackViewAlignmentLeading : UIStackViewAlignmentCenter;

    _progress.hidden = state != SGModelDownloading;
    _progress.progressTintColor = SGGreen();
    [_progress setProgress:progress animated:!UIAccessibilityIsReduceMotionEnabled() && progress > _progress.progress];

    BOOL done = state == SGModelReady;
    UIButtonConfiguration *look = done ? [UIButtonConfiguration plainButtonConfiguration] : [UIButtonConfiguration filledButtonConfiguration];
    look.attributedTitle = [[NSAttributedString alloc] initWithString:SGL(title) attributes:@{NSFontAttributeName: font}];
    look.image = [UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithFont:font scale:UIImageSymbolScaleSmall]];
    look.imagePadding = 6;
    look.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    look.baseForegroundColor = done ? SGGrey() : SGOnAccent();
    if (!done) look.baseBackgroundColor = SGGreen();
    if (done) look.contentInsets = NSDirectionalEdgeInsetsZero;   // no capsule to stand in: the word ends where the rows do
    _button.configuration = look;
    _button.userInteractionEnabled = !done;
    _button.accessibilityTraits = done ? UIAccessibilityTraitStaticText : UIAccessibilityTraitButton;

    _remove.hidden = _removeLine.hidden = !removable;
    _others.hidden = _othersLine.hidden = others <= 0;
    [self title:self.removeName on:_remove];
    [self title:[NSString stringWithFormat:@"%@ · %@", self.othersName, SGModelBytes(others)] on:_others];

    if (!resize) return;
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:^{ [self invalidateIntrinsicContentSize]; }];
    else [self invalidateIntrinsicContentSize];
}

// Capped, and smaller where the names do not fit side by side: a segment does not wrap, and VoiceOver and the large
// content viewer read it whole.
- (void)fitTitles {
    static const CGFloat kSmallest = 11, kPadding = 20;   // a segment's own, both sides
    UIFont *font = SGCappedFont(SGTitleFont(), 17);
    CGFloat width = 0, room = self.contentView.bounds.size.width - kPadding * _models.numberOfSegments;
    for (NSUInteger i = 0; i < _models.numberOfSegments; i++) width += [[_models titleForSegmentAtIndex:i] sizeWithAttributes:@{NSFontAttributeName: font}].width;
    if (room > 0 && width > room) font = [font fontWithSize:fmax(kSmallest, floor(font.pointSize * room / width))];
    if ([font isEqual:_titleFont]) return;
    _titleFont = font;
    [_models setTitleTextAttributes:@{NSFontAttributeName: font} forState:UIControlStateNormal];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self fitTitles];
}

- (void)title:(NSString *)title on:(UIButton *)button {
    UIButtonConfiguration *look = button.configuration;
    look.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName: SGTitleFont()}];
    button.configuration = look;
}

#pragma mark - what it does

// The card's button: the download, the update, their pause or their leave to use cellular.
- (void)modelTapped {
    if (self.missing) {
        SGShowNotice(nil, _name, self.missing);
        return;
    }
    SGModelStore *store = _store;
    switch (store.state) {
        case SGModelMissing: {
            NSString *failure = store.error ? [NSString stringWithFormat:SGL(@"The last try failed: %@\n\n"), store.error] : @"";
            SGModelAsk(self.downloadTitle, [self downloadMessageAfter:failure], SGL(@"Download"), NO, ^{ [store download]; });
            break;
        }
        case SGModelDownloading: {
            if (store.waiting && !store.overCellular) {
                SGModelAsk(SGL(@"Download over cellular?"), [NSString stringWithFormat:SGL(@"The download waits for Wi-Fi. Over cellular or a Low Data Mode network it uses up to %@ of your plan."),
                                                        store.downloadText], SGL(@"Use cellular"), NO, ^{ [store downloadOverCellular]; });
                break;
            }
            SGModelAsk(SGL(@"Pause the download?"), SGL(@"What has come in is kept, so the next download carries on from it."), SGL(@"Pause"), NO, ^{ [store cancel]; });
            break;
        }
        case SGModelReady:
            break;
    }
}

- (void)chose {
    NSInteger model = _models.selectedSegmentIndex, was = _store.chosen;
    // Back on the one chosen until the switch is made, which a Cancel leaves undone.
    _models.selectedSegmentIndex = was;
    if (model == was) return;
    void (^choose)(void) = ^{
        self.store.chosen = model;
        [self refresh];
        self->_changed();
    };
    if (!_store.downloading) choose();
    else SGModelAsk(SGL(@"Stop the download?"), self.switchMessage, SGL(@"Switch"), NO, choose);
}

- (void)removeTapped {
    BOOL partial = _store.state != SGModelReady && !self.update;
    SGModelAsk(partial ? SGL(@"Remove the paused download?") : self.removeTitle,
               partial ? [NSString stringWithFormat:SGL(@"It frees %@. A new download starts from the beginning."), SGModelBytes(_store.pausedBytes)] : self.removeMessage,
               SGL(@"Remove"), YES, ^{
                   [self willRemove];
                   [self.store remove];
                   [self refresh];
                   self->_changed();
               });
}

- (void)removeOthersTapped {
    SGModelAsk(self.othersTitle, self.othersMessage, SGL(@"Remove"), YES, ^{
        [self.store removeOthers];
        [self refresh];
        self->_changed();
    });
}

#pragma mark - what a subclass says

- (BOOL)update { return NO; }
- (NSString *)partly { return nil; }
- (NSString *)missing { return nil; }
- (NSString *)meterTitle { return nil; }
- (NSInteger)stepsOf:(NSInteger)model { return 0; }
- (NSString *)wordOf:(NSInteger)model { return nil; }
- (NSString *)summaryOf:(NSInteger)model { return nil; }
- (NSString *)downloadTitle { return nil; }
- (NSString *)downloadMessageAfter:(NSString *)failure { return failure; }
- (NSString *)switchMessage { return nil; }
- (NSString *)removeName { return nil; }
- (NSString *)removeTitle { return nil; }
- (NSString *)removeMessage { return nil; }
- (NSString *)othersName { return nil; }
- (NSString *)othersTitle { return nil; }
- (NSString *)othersMessage { return nil; }
- (void)willRemove {}

@end
