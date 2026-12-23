#import "SGSingModelPicker.h"
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Sing.h"
#import <sys/utsname.h>

// Chips before the A14 (the iPhone XS, XR, 11 and SE 2: iPhone11,x and iPhone12,x) are untested and may not keep up.
static BOOL untestedChip(void) {
    struct utsname name;
    int major = 0;
    return uname(&name) == 0 && sscanf(name.machine, "iPhone%d,", &major) == 1 && major < 13;
}

static void ask(NSString *title, NSString *message, NSString *action, BOOL destructive, void (^then)(void)) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:SGL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:action style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) { then(); }]];
    [SGTopController() presentViewController:alert animated:YES completion:nil];
}

static NSString *bytes(long long count) {
    return [NSByteCountFormatter stringFromByteCount:count countStyle:NSByteCountFormatterCountStyleFile];
}

// The card's state: with the old model, its update reads as the model's download, worded as an update.
static SGSingModelState cardState(void) {
    if (SGSingModelUpdateDownloading()) return SGSingModelDownloading;
    if (SGSingModelUpdateAvailable()) return SGSingModelMissing;
    return SGSingModelCurrentState();
}

static NSString *modelValue(void) {
    if (!SGSingOSSupported()) return @"Unavailable";
    BOOL update = SGSingModelUpdateAvailable();
    switch (cardState()) {
        case SGSingModelDownloading:
            if (SGSingModelChecking()) return @"Checking…";
            if (SGSingModelWaitingForNetwork()) return SGSingModelOverCellular() ? @"Waiting for the network" : @"Waiting for Wi-Fi";
            return [NSString stringWithFormat:@"%.0f%%", SGSingModelProgress() * 100];
        case SGSingModelReady: break;   // the button says it
        case SGSingModelMissing:
            if (SGSingModelError()) return update ? @"Update failed, try again" : @"Failed, try again";
            if (SGSingModelPausedBytes()) {
                return [NSString stringWithFormat:SGL(update ? @"Update paused · %@ of %@" : @"Paused · %@ of %@"), bytes(SGSingModelPausedBytes()), SGSingModelSizeText()];
            }
            return [NSString stringWithFormat:SGL(@"Update available · %@"), SGSingModelSizeText()];
    }
    return @"";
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

@implementation SGSingModelPicker {
    void (^_changed)(void);
    UISegmentedControl *_models;
    UILabel *_summary, *_quality, *_word, *_status;
    UIStackView *_qualityTitle, *_footer;
    UIView *_meter, *_removeLine, *_othersLine;
    NSArray<UIView *> *_pips;
    UIProgressView *_progress;
    UIButton *_button, *_remove, *_others;
    NSArray *_shown, *_shape;   // what the card last showed, and what of it sets its height
}

- (instancetype)initWithChange:(void (^)(void))changed {
    if (!(self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) return nil;
    _changed = [changed copy];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];

    _models = [[UISegmentedControl alloc] initWithItems:@[SGL(@"Best quality"), SGL(@"Light"), SGL(@"Instruments")]];
    _models.apportionsSegmentWidthsByContent = YES;
    _models.accessibilityLabel = SGL(@"Voice model");
    [_models addTarget:self action:@selector(chose) forControlEvents:UIControlEventValueChanged];
    [_models.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    _summary = label(UIColor.whiteColor);
    _quality = label(UIColor.whiteColor);
    _quality.text = SGL(@"Voice removal");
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
    _meter.accessibilityLabel = SGL(@"Voice removal");

    _progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progress.trackTintColor = emptyTrack();
    _progress.accessibilityLabel = SGL(@"Voice model");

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
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:SGSingChangedNotification object:nil];
    return self;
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

- (void)refresh {
    SGSingModelKind kind = SGSingChosenModel();
    SGSingModelState state = cardState();
    BOOL update = SGSingModelUpdateAvailable(), supported = SGSingOSSupported();
    long long paused = SGSingModelPausedBytes(), others = SGSingOtherModelsBytes();
    BOOL failed = state == SGSingModelMissing && SGSingModelError() != nil;
    BOOL removable = SGSingModelCurrentState() == SGSingModelReady || paused > 0;

    NSString *size = SGSingModelSizeText(), *status = size;
    BOOL plain = supported && (state == SGSingModelReady || (state == SGSingModelMissing && !failed && !paused && !update));
    if (!plain) {
        NSString *value = SGL(modelValue());
        status = [value containsString:size] ? value : [NSString stringWithFormat:@"%@\n%@", size, value];
    }

    NSString *title, *symbol;
    if (state == SGSingModelReady) {
        title = @"Downloaded";
        symbol = @"checkmark";
    } else if (state == SGSingModelDownloading) {
        BOOL cellular = SGSingModelWaitingForNetwork() && !SGSingModelOverCellular();
        title = cellular ? @"Use cellular" : @"Pause";
        symbol = cellular ? @"antenna.radiowaves.left.and.right" : @"pause.fill";
    } else {
        title = paused ? @"Resume" : update ? @"Update" : @"Download";
        symbol = @"arrow.down";
    }
    float progress = state == SGSingModelDownloading ? (float)SGSingModelProgress() : 0;
    UIFont *font = SGTitleFont();
    BOOL large = SGAccessibilityTextSize();

    NSArray *shown = @[@(kind), @(state), status, title, @(failed), @(removable), @(others), @(progress), font, @(large)];
    if ([shown isEqualToArray:_shown]) return;
    _shown = shown;
    // Not the percentage: a running download does not measure the row again.
    NSArray *shape = @[@(kind), @(state), title, @(removable), @(others > 0), @([status componentsSeparatedByString:@"\n"].count)];
    BOOL resize = _shape && ![shape isEqualToArray:_shape];
    _shape = shape;

    _models.selectedSegmentIndex = kind;
    // Capped: a segment does not wrap, and VoiceOver and the large content viewer read it whole.
    [_models setTitleTextAttributes:@{NSFontAttributeName: SGCappedFont(font, 17)} forState:UIControlStateNormal];

    // The vocals on the same 50 songs: 11.62 dB for the full model, 9.15 for Instruments (harness/sing/README.md);
    // the light one scored under the full one on speech and was heard to be well under. A rank, not a measure, so
    // three steps. No speed: none of them is timed on an iPhone but Light, which was no faster than the full one.
    NSInteger steps = kind == SGSingModelFull ? 3 : kind == SGSingModelStems ? 2 : 1;
    _summary.text = SGL(kind == SGSingModelFull ? @"The full model, for recent iPhones"
                        : kind == SGSingModelStems ? _instrumentsLine ?: @"Also separates the drums and the bass, each with its own slider"
                        : @"A small model for older iPhones. The music dips under the voice");
    _word.text = SGL(steps == 3 ? @"Cleanest" : steps == 2 ? @"Clean" : @"Least clean");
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

    _progress.hidden = state != SGSingModelDownloading;
    _progress.progressTintColor = SGGreen();
    [_progress setProgress:progress animated:!UIAccessibilityIsReduceMotionEnabled() && progress > _progress.progress];

    BOOL done = state == SGSingModelReady;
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
    [self title:SGL(@"Remove voice model") on:_remove];
    [self title:[NSString stringWithFormat:@"%@ · %@", SGL(@"Remove the other models"), bytes(others)] on:_others];

    if (!resize) return;
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:^{ [self invalidateIntrinsicContentSize]; }];
    else [self invalidateIntrinsicContentSize];
}

- (void)title:(NSString *)title on:(UIButton *)button {
    UIButtonConfiguration *look = button.configuration;
    look.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{NSFontAttributeName: SGTitleFont()}];
    button.configuration = look;
}

#pragma mark - what it does

// The card's button: the download, the update, their pause or their leave to use cellular.
- (void)modelTapped {
    if (!SGSingOSSupported()) {
        SGShowNotice(nil, SGL(@"Voice model"), SGSingMissing());
        return;
    }
    switch (cardState()) {
        case SGSingModelMissing: {
            BOOL update = SGSingModelUpdateAvailable();
            NSString *message = [NSString stringWithFormat:SGL(@"%@%@%@ from Hugging Face. It waits for Wi-Fi unless you let it use cellular. It stays on this iPhone, and no audio leaves it."),
                                 SGSingModelError() ? [NSString stringWithFormat:SGL(@"The last try failed: %@\n\n"), SGSingModelError()] : @"",
                                 update ? SGL(@"The new voice model runs on the Neural Engine, faster and cooler, and Karaoke keeps the one it has until it is in. ") : @"",
                                 SGSingModelSizeText()];
            if (untestedChip()) {
                message = [message stringByAppendingString:SGL(SGSingChosenModel() != SGSingModelFull
                    ? @"\n\nKaraoke is tested on the iPhone 15 Pro. On iPhones older than the iPhone 12 it may not keep up, even with a small model."
                    : @"\n\nKaraoke is tested on the iPhone 15 Pro. On iPhones older than the iPhone 12 it may not keep up; the light model has a better chance.")];
            }
            NSString *title = SGL(SGSingModelPausedBytes() ? (update ? @"Carry on with the update?" : @"Carry on with the download?")
                                                           : (update ? @"Download the update?" : @"Download the voice model?"));
            ask(title, message, SGL(@"Download"), NO, ^{ SGSingDownloadModel(); });
            break;
        }
        case SGSingModelDownloading:
            if (SGSingModelWaitingForNetwork() && !SGSingModelOverCellular()) {
                ask(SGL(@"Download over cellular?"), [NSString stringWithFormat:SGL(@"The download waits for Wi-Fi. Over cellular or a Low Data Mode network it uses up to %@ of your plan."),
                                                 SGSingModelSizeText()], SGL(@"Use cellular"), NO, ^{ SGSingDownloadModelOverCellular(); });
                break;
            }
            ask(SGL(@"Pause the download?"), SGL(@"What has come in is kept, so the next download carries on from it."), SGL(@"Pause"), NO, ^{ SGSingCancelModelDownload(); });
            break;
        case SGSingModelReady:
            break;
    }
}

- (void)chose {
    SGSingModelKind kind = _models.selectedSegmentIndex, was = SGSingChosenModel();
    // Back on the one chosen until the switch is made, which a Cancel leaves undone.
    _models.selectedSegmentIndex = was;
    if (kind == was) return;
    void (^choose)(void) = ^{
        SGSetSingChosenModel(kind);
        [self refresh];
        self->_changed();
    };
    BOOL downloading = SGSingModelCurrentState() == SGSingModelDownloading || SGSingModelUpdateDownloading();
    if (!downloading) choose();
    else ask(SGL(@"Stop the download?"), SGL(@"The voice model coming in stops, and what has come in is kept for when you choose it again."), SGL(@"Switch"), NO, choose);
}

- (void)removeTapped {
    BOOL partial = SGSingModelCurrentState() != SGSingModelReady;
    ask(SGL(partial ? @"Remove the paused download?" : @"Remove the voice model?"),
        partial ? [NSString stringWithFormat:SGL(@"It frees %@. A new download starts from the beginning."), bytes(SGSingModelPausedBytes())]
                : [NSString stringWithFormat:SGL(@"It frees %@. Karaoke needs it again to turn the vocals down."), SGSingModelInUseSizeText()],
        SGL(@"Remove"), YES, ^{
            SGSetSingOn(NO);
            SGSetStageOn(NO);
            SGSingDeleteModel();
            [self refresh];
            self->_changed();
        });
}

- (void)removeOthersTapped {
    ask(SGL(@"Remove the other models?"), [NSString stringWithFormat:SGL(@"Karaoke uses only the chosen model. Removing the others frees %@, and choosing one again downloads it again."),
                                     bytes(SGSingOtherModelsBytes())],
        SGL(@"Remove"), YES, ^{
            SGSingDeleteOtherModels();
            [self refresh];
            self->_changed();
        });
}

@end
