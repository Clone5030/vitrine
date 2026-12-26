// Ported from EeveeSpotify Reincarnated (GPL-3.0) and Spot-SponsorBlock-Extension.
#import "SGSponsorBlockToast.h"
#import "SGSponsorBlock.h"
#import "Core/SGCore.h"
#import "Core/SGBackdropLuma.h"
#import "Core/SGViewTree.h"
#import "Settings/SGPageStyle.h"

@interface SGSponsorBlockToastView : UIView
@property (nonatomic, readonly) BOOL prompt;   // a Skip banner, which always has a close button
- (void)showCloseButton:(BOOL)shown;
@end

// VoiceOver or Switch Control turned on or off while `toast` was up.
static void assistiveChanged(SGSponsorBlockToastView *toast);

@implementation SGSponsorBlockToastView {
    UIVisualEffectView *_blur;
    UIView *_dotView;
    UILabel *_label;
    UIButton *_actionButton;
    void (^_actionHandler)(void);
    UIButton *_voteButton;
    void (^_voteHandler)(void);
    UIButton *_closeButton;
    UIColor *_actionColor;   // the title's over clear glass
}

- (instancetype)initWithMessage:(NSString *)message
                    buttonTitle:(NSString *)buttonTitle
                         prompt:(BOOL)prompt
                  categoryColor:(UIColor *)categoryColor
                         action:(void (^)(void))action
                           vote:(void (^)(void))vote
                      closeable:(BOOL)closeable {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _prompt = prompt;
    _actionHandler = [action copy];
    _voteHandler = [vote copy];

    self.layer.cornerRadius = 20;
    self.layer.masksToBounds = YES;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    _blur = [[UIVisualEffectView alloc] initWithEffect:SGGlassEffect()];
    _blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_blur];
    SGShapeGlass(_blur, 20, YES);

    if (categoryColor) {
        _dotView = [UIView new];
        _dotView.backgroundColor = categoryColor;
        _dotView.layer.cornerRadius = 4;
        _dotView.layer.masksToBounds = YES;
        [_blur.contentView addSubview:_dotView];
    }

    // The banner is no wider than the screen, so its words stop growing before the longest fills a line by itself.
    CGFloat textSize = MIN([UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline].pointSize, 21);

    _label = [UILabel new];
    _label.text = message;
    _label.textColor = UIColor.whiteColor;
    _label.font = [UIFont systemFontOfSize:textSize weight:UIFontWeightMedium];
    _label.numberOfLines = 0;
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    [_blur.contentView addSubview:_label];

    _actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_actionButton setTitle:buttonTitle ?: @"Action" forState:UIControlStateNormal];
    _actionButton.titleLabel.font = [UIFont systemFontOfSize:textSize weight:UIFontWeightBold];
    _actionColor = prompt
        ? [UIColor colorWithRed:0.25 green:0.65 blue:1.0 alpha:1.0]
        : [UIColor colorWithRed:0.12 green:0.84 blue:0.38 alpha:1.0];
    [_actionButton setTitleColor:_actionColor forState:UIControlStateNormal];
    [_actionButton addTarget:self action:@selector(buttonTapped) forControlEvents:UIControlEventTouchUpInside];
    [_blur.contentView addSubview:_actionButton];

    if (vote) {
        _voteButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_voteButton setImage:[UIImage systemImageNamed:@"hand.thumbsup"] forState:UIControlStateNormal];
        _voteButton.tintColor = UIColor.whiteColor;
        _voteButton.accessibilityLabel = SGL(@"Vote on this segment");
        [_voteButton addTarget:self action:@selector(voteTapped) forControlEvents:UIControlEventTouchUpInside];
        [_blur.contentView addSubview:_voteButton];
    }

    [self showCloseButton:closeable];

    UISwipeGestureRecognizer *swipeUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedUp)];
    swipeUp.direction = UISwipeGestureRecognizerDirectionUp;
    [self addGestureRecognizer:swipeUp];

    return self;
}

- (void)showCloseButton:(BOOL)shown {
    if (shown == (_closeButton != nil)) return;
    if (shown) {
        _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_closeButton setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:
                                [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        _closeButton.tintColor = [UIColor colorWithWhite:1 alpha:0.75];
        _closeButton.accessibilityLabel = SGL(@"Close");
        [_closeButton addTarget:self action:@selector(swipedUp) forControlEvents:UIControlEventTouchUpInside];
        [_blur.contentView addSubview:_closeButton];
    } else {
        [_closeButton removeFromSuperview];
        _closeButton = nil;
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _blur.frame = self.bounds;
    BOOL oneLine = self.bounds.size.height <= 48;
    CGFloat radius = oneLine ? self.bounds.size.height / 2.0 : 24;
    SGShapeGlass(_blur, radius, oneLine);
    self.layer.cornerRadius = radius;

    CGSize buttonSize = [_actionButton sizeThatFits:CGSizeMake(120, CGFLOAT_MAX)];
    CGFloat btnWidth = MAX(56.0, buttonSize.width + 20.0);
    CGFloat left = 14, height = self.bounds.size.height;
    if (_dotView) {
        _dotView.frame = SGMirrored(self, CGRectMake(left, (height - 8) / 2.0, 8, 8));
        left += 16;
    }

    CGFloat right = self.bounds.size.width - 6;
    if (_closeButton) {
        right = self.bounds.size.width - 44;
        _closeButton.frame = SGMirrored(self, CGRectMake(right, 0, 44, height));
    }
    right -= btnWidth;
    _actionButton.frame = SGMirrored(self, CGRectMake(right, 0, btnWidth, height));
    if (_voteButton) {
        right -= 44;
        _voteButton.frame = SGMirrored(self, CGRectMake(right, 0, 44, height));
    }

    CGFloat maxLabelWidth = MAX(40, right - left - 8);
    CGSize labelSize = [_label sizeThatFits:CGSizeMake(maxLabelWidth, CGFLOAT_MAX)];
    CGFloat labelWidth = MIN(labelSize.width, maxLabelWidth);
    _label.frame = SGMirrored(self, CGRectMake(left, (height - labelSize.height) / 2.0, labelWidth, labelSize.height));
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGFloat maxTotalWidth = size.width > 0 ? size.width : 340;
    CGSize buttonSize = [_actionButton sizeThatFits:CGSizeMake(120, CGFLOAT_MAX)];
    CGFloat btnWidth = MAX(56.0, buttonSize.width + 20.0);
    CGFloat overhead = 14 + (_dotView ? 16 : 0) + 8 + btnWidth + (_closeButton ? 44 : 6) + (_voteButton ? 44 : 0);
    CGFloat maxLabelWidth = MAX(40, maxTotalWidth - overhead);
    CGSize labelSize = [_label sizeThatFits:CGSizeMake(maxLabelWidth, CGFLOAT_MAX)];
    CGFloat totalWidth = MIN(maxTotalWidth, MIN(labelSize.width, maxLabelWidth) + overhead);
    CGFloat contentHeight = MAX(labelSize.height, buttonSize.height);
    CGFloat totalHeight = MAX(_closeButton ? 44.0 : 40.0, contentHeight + 16.0);
    return CGSizeMake(totalWidth, totalHeight);
}

- (void)buttonTapped {
    self.userInteractionEnabled = NO;
    void (^handler)(void) = _actionHandler;
    _actionHandler = nil;
    [SGSponsorBlockToast dismissImmediate:YES];
    if (handler) handler();
}

- (void)voteTapped {
    void (^handler)(void) = _voteHandler;
    [SGSponsorBlockToast dismissImmediate:YES];
    if (handler) handler();
}

- (void)swipedUp {
    [SGSponsorBlockToast dismissImmediate:NO];
}

// Dimmed as the tab bar is, when what is behind is bright. Measured along its width, so a white cover under one end counts.
- (void)keepReadable {
    SGKeepGlassReadableThen(self, _blur, ^(UIView *toast, BOOL dimmed) { [(SGSponsorBlockToastView *)toast setDimmed:dimmed]; });
    SGMeasureBehind(self, self.bounds);
}

// The blue and the green are too faint on the dimmed glass over white (2.2:1 and 2.9:1). White is 5.7:1 there.
- (void)setDimmed:(BOOL)dimmed {
    [_actionButton setTitleColor:dimmed ? UIColor.whiteColor : _actionColor forState:UIControlStateNormal];
}

// Until the banner goes, so that what turns on or off meanwhile gives or takes its close button and its timer.
- (void)watchAssistive {
    for (NSNotificationName name in @[UIAccessibilityVoiceOverStatusDidChangeNotification, UIAccessibilitySwitchControlStatusDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(assistiveStatusChanged) name:name object:nil];
    }
}

- (void)stopWatchingAssistive {
    for (NSNotificationName name in @[UIAccessibilityVoiceOverStatusDidChangeNotification, UIAccessibilitySwitchControlStatusDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:name object:nil];
    }
}

- (void)assistiveStatusChanged {
    dispatch_async(dispatch_get_main_queue(), ^{ assistiveChanged(self); });
}

// The tracker under the banner goes with it.
- (void)willMoveToSuperview:(UIView *)superview {
    [super willMoveToSuperview:superview];
    if (!superview) SGStopBehind(self);
}

// VoiceOver's two-finger scrub puts the toast away, as the swipe up does.
- (BOOL)accessibilityPerformEscape {
    [SGSponsorBlockToast dismissImmediate:NO];
    return YES;
}

@end

static SGSponsorBlockToastView *sg_currentToast;
static NSString *sg_currentToastSegmentUUID;
static dispatch_block_t sg_dismissBlock;
static CFTimeInterval sg_toastShownStamp;

static void dismissAfter(NSTimeInterval delay) {
    if (delay <= 0 || SGKeepsControlsUp()) return;
    sg_dismissBlock = dispatch_block_create(0, ^{
        // Either may have been turned on since.
        if (!SGKeepsControlsUp()) [SGSponsorBlockToast dismiss];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), sg_dismissBlock);
}

// Sized to what it holds and centred under `top`. By bounds and centre, as it may be in the middle of growing in.
static void placeToast(SGSponsorBlockToastView *toast, UIView *parent, CGFloat top) {
    CGSize size = [toast sizeThatFits:CGSizeMake(MAX(200, parent.bounds.size.width - 32), 40)];
    toast.bounds = CGRectMake(0, 0, size.width, size.height);
    toast.center = CGPointMake(parent.bounds.size.width / 2, top + size.height / 2);
    [toast setNeedsLayout];
    [toast layoutIfNeeded];
}

static void assistiveChanged(SGSponsorBlockToastView *toast) {
    UIView *parent = toast.superview;
    if (toast != sg_currentToast || !parent) return;
    CGFloat top = toast.center.y - toast.bounds.size.height / 2;
    [toast showCloseButton:toast.prompt || SGKeepsControlsUp()];
    placeToast(toast, parent, top);
    SGMeasureBehind(toast, toast.bounds);
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
    // The banner's time starts again: what was left of it may be nothing.
    sg_toastShownStamp = CACurrentMediaTime();
    [SGSponsorBlockToast updateActiveToastTimeout];
}

static UIView *targetToastParent(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState != UISceneActivationStateForegroundActive &&
            windowScene.activationState != UISceneActivationStateForegroundInactive) continue;
        UIWindow *fallback = nil;
        for (UIWindow *w in windowScene.windows) {
            if (w.hidden || w.alpha < 0.01 || !w.rootViewController) continue;
            NSString *cls = NSStringFromClass(w.class);
            if ([cls containsString:@"SheetWindow"] || [cls containsString:@"TextEffects"] || [cls containsString:@"Keyboard"]) continue;
            if (w.isKeyWindow) return w;
            if (!fallback) fallback = w;
        }
        if (fallback) return fallback;
    }
    UIViewController *top = SGTopController();
    return top.view.window ?: top.view;
}

static NSString *formatSegmentDuration(NSTimeInterval duration) {
    return duration < 1.0 ? nil : SGLDuration(duration, NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond);
}

@implementation SGSponsorBlockToast

+ (void)showWithMessage:(NSString *)message
            buttonTitle:(NSString *)buttonTitle
          categoryColor:(UIColor *)categoryColor
            segmentUUID:(NSString *)segmentUUID
        displayDuration:(NSTimeInterval)displayDuration
                 action:(void (^)(void))action
                   vote:(void (^)(void))vote {
    void (^work)(void) = ^{
        [self dismissImmediate:YES];

        UIView *parent = targetToastParent();
        if (!parent || parent.bounds.size.width <= 0) return;

        SGSponsorBlockToastView *toast = [[SGSponsorBlockToastView alloc] initWithMessage:message
                                                                              buttonTitle:buttonTitle
                                                                                   prompt:segmentUUID.length > 0
                                                                            categoryColor:categoryColor
                                                                                   action:action
                                                                                     vote:vote
                                                                                closeable:segmentUUID.length > 0 || SGKeepsControlsUp()];
        CGFloat topInset = 30;
        if (parent.safeAreaInsets.top > 0) {
            topInset = parent.safeAreaInsets.top + 10;
        } else if ([parent isKindOfClass:UIWindow.class]) {
            UIViewController *root = ((UIWindow *)parent).rootViewController;
            if (root.view.safeAreaInsets.top > 0) topInset = root.view.safeAreaInsets.top + 10;
        }
        toast.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        placeToast(toast, parent, topInset);

        // Under Reduce Motion the toast only fades in, without growing.
        BOOL still = UIAccessibilityIsReduceMotionEnabled();
        toast.alpha = 0;
        if (!still) toast.transform = CGAffineTransformMakeScale(0.85, 0.85);
        // Over its siblings by depth too, so the tracker under it measures what they draw.
        toast.layer.zPosition = 1;
        [parent addSubview:toast];
        [toast keepReadable];
        [toast watchAssistive];
        sg_currentToast = toast;
        sg_currentToastSegmentUUID = [segmentUUID copy];
        sg_toastShownStamp = CACurrentMediaTime();
        // The toast comes unasked, so VoiceOver reads it out when it comes rather than waiting to be led to it.
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);

        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            toast.alpha = 1.0;
            toast.transform = CGAffineTransformIdentity;
        } completion:nil];

        dismissAfter(displayDuration);
    };

    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

+ (void)showWithCategory:(NSString *)category
                duration:(NSTimeInterval)duration
             undoHandler:(void (^)(void))undoHandler
             voteHandler:(void (^)(void))voteHandler {
    NSString *name = SGL(SGSponsorBlockCategoryDisplayName(category));
    NSString *durStr = formatSegmentDuration(duration);
    NSString *msg = [NSString stringWithFormat:SGL(@"Skipped %@"), durStr ? [NSString stringWithFormat:@"%@ (%@)", name, durStr] : name];
    NSTimeInterval undoTimeout = SGSponsorBlockToastDuration();
    [self showWithMessage:msg
              buttonTitle:SGL(@"Undo")
            categoryColor:SGSponsorBlockCategoryColor(category)
              segmentUUID:nil
          displayDuration:undoTimeout
                   action:undoHandler
                     vote:voteHandler];
}

+ (void)showPromptForSegment:(SGSponsorBlockSegment *)segment
                   remaining:(NSTimeInterval)remaining
                 skipHandler:(void (^)(void))skipHandler
                 voteHandler:(void (^)(void))voteHandler {
    if (!segment.uuid.length) return;
    NSString *name = SGL(SGSponsorBlockCategoryDisplayName(segment.category));
    NSString *durStr = formatSegmentDuration(remaining);
    NSString *msg = durStr ? [NSString stringWithFormat:@"%@ (%@)", name, durStr]
                           : [NSString stringWithFormat:SGL(@"%@ detected"), name];
    NSTimeInterval promptPref = SGSponsorBlockPromptDuration();
    NSTimeInterval displaySeconds = (promptPref > 0 && promptPref < SGSponsorBlockPromptDurationInfinite) ? promptPref : 0;
    [self showWithMessage:msg
              buttonTitle:SGL(@"Skip")
            categoryColor:SGSponsorBlockCategoryColor(segment.category)
              segmentUUID:segment.uuid
          displayDuration:displaySeconds
                   action:skipHandler
                     vote:voteHandler];
}

+ (BOOL)isPresentingPromptForSegment:(SGSponsorBlockSegment *)segment {
    if (!segment.uuid.length) return NO;
    return sg_currentToast != nil && [sg_currentToastSegmentUUID isEqualToString:segment.uuid];
}

+ (BOOL)isPresentingUndoToast {
    return sg_currentToast != nil && sg_currentToastSegmentUUID.length == 0;
}

+ (void)updateActiveToastTimeout {
    void (^work)(void) = ^{
        if (!sg_currentToast) return;
        if (sg_dismissBlock) {
            dispatch_block_cancel(sg_dismissBlock);
            sg_dismissBlock = nil;
        }
        NSTimeInterval timeout = 0;
        if (sg_currentToastSegmentUUID.length) {
            NSTimeInterval promptPref = SGSponsorBlockPromptDuration();
            if (promptPref > 0 && promptPref < SGSponsorBlockPromptDurationInfinite) {
                timeout = promptPref;
            }
        } else {
            if (!SGSponsorBlockSubSwitchEnabled(SGKeySponsorBlockShowToast)) {
                [self dismiss];
                return;
            }
            timeout = SGSponsorBlockToastDuration();
        }
        if (timeout > 0) {
            CFTimeInterval elapsed = sg_toastShownStamp > 0 ? MAX(0.0, CACurrentMediaTime() - sg_toastShownStamp) : 0.0;
            dismissAfter(MAX(0.25, timeout - elapsed));
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

+ (void)dismissIfPromptForSegment:(SGSponsorBlockSegment *)segment {
    if (!segment.uuid.length) return;
    void (^work)(void) = ^{
        if ([sg_currentToastSegmentUUID isEqualToString:segment.uuid]) {
            [self dismissImmediate:NO];
        }
    };
    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

+ (void)dismiss {
    [self dismissImmediate:NO];
}

+ (void)dismissImmediate:(BOOL)immediate {
    void (^work)(void) = ^{
        if (sg_dismissBlock) {
            dispatch_block_cancel(sg_dismissBlock);
            sg_dismissBlock = nil;
        }
        sg_currentToastSegmentUUID = nil;
        sg_toastShownStamp = 0;
        if (!sg_currentToast) return;
        SGSponsorBlockToastView *toast = sg_currentToast;
        sg_currentToast = nil;
        toast.userInteractionEnabled = NO;
        [toast stopWatchingAssistive];

        if (immediate) {
            [toast removeFromSuperview];
            return;
        }

        BOOL still = UIAccessibilityIsReduceMotionEnabled();
        [UIView animateWithDuration:0.2 animations:^{
            toast.alpha = 0;
            if (!still) toast.transform = CGAffineTransformMakeScale(0.9, 0.9);
        } completion:^(BOOL finished) {
            [toast removeFromSuperview];
        }];
    };

    if (NSThread.isMainThread) work();
    else dispatch_async(dispatch_get_main_queue(), work);
}

@end
