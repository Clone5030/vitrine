#import "Core/SGCore.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/LyricsTranslation/BatchTranslation.h"
#import "AlbumQueue.h"

@interface SGAlbumQueuePage : NSObject
+ (NSString *)albumURI:(id)controller;
@end

static char kURIKey, kRowKey, kNativeKey, kSeenKey;
static NSString *sg_pending;
static CFTimeInterval sg_markedAt;
static NSString *const kPageClass = @"_TtC28CreativeWorkPlatform_PageKit24CreativeWorkTemplateView";

static NSString *SGAlbumQueueURIForView(UIView *view) {
    // The page model is the authority; a track's own ⋯ shares the page but has another identifier.
    static Class pageClass;
    if (!pageClass) pageClass = NSClassFromString(kPageClass);
    UIView *page = view;
    while (page && ![page isKindOfClass:pageClass]) page = page.superview;
    if (!page) return nil;
    NSString *uri;
    for (UIResponder *r = page.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            uri = [SGAlbumQueuePage albumURI:r];
            if (uri) break;
        }
    }
    if (!SGAlbumQueueIsAlbumURI(uri)) return nil;
    NSString *identifier = [SGAlbumQueueButtonPrefix stringByAppendingString:[uri substringFromIndex:@"spotify:album:".length]];
    if (![view.accessibilityIdentifier isEqualToString:identifier]) return nil;
    for (UIView *v = view; v != page; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:@"CreativeWorkPlatform.Header"]) return uri;
    }
    // A pinned button lives outside the header. Find the original inside the header only.
    __block BOOL matches = NO;
    SGForEachView(page, ^(UIView *header) {
        if (![header.accessibilityIdentifier isEqualToString:@"CreativeWorkPlatform.Header"]) return;
        SGForEachView(header, ^(UIView *v) { if ([v.accessibilityIdentifier isEqualToString:identifier]) matches = YES; });
    });
    return matches ? uri : nil;
}

void SGAlbumQueueMarkSource(UIView *view) {
    sg_pending = SGAlbumQueueURIForView(view);
    sg_markedAt = CACurrentMediaTime();
    SGBatchTranslationMarkSource(view);
}

static UITableView *tableIn(UIView *view, NSUInteger depth) {
    if ([view isKindOfClass:UITableView.class]) return (UITableView *)view;
    if (depth > 6) return nil;
    for (UIView *child in view.subviews) {
        UITableView *table = tableIn(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

// Spotify's item number "11" first, so another language still matches, then the English title, as
// Redesigned/ContextMenu's quickItems() does for a sheet without the number.
static BOOL isNativeQueueView(UIView *view) {
    if ([view.accessibilityIdentifier isEqualToString:@"11"]) return YES;
    if (![view isKindOfClass:UILabel.class]) return NO;
    NSString *title = [((UILabel *)view).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [title.lowercaseString isEqualToString:@"add to queue"];
}

static BOOL hasNativeQueueRow(UITableView *table) {
    for (NSInteger section = 0; section < table.numberOfSections; section++) {
        for (NSInteger index = 0; index < [table numberOfRowsInSection:section]; index++) {
            NSIndexPath *path = [NSIndexPath indexPathForRow:index inSection:section];
            UITableViewCell *cell = [table cellForRowAtIndexPath:path];
            cell = cell ?: [table.dataSource tableView:table cellForRowAtIndexPath:path];
            __block BOOL found = NO;
            SGForEachView(cell, ^(UIView *v) { if (isNativeQueueView(v)) found = YES; });
            if (found) return YES;
        }
    }
    return NO;
}

static UIWindow *activeWindow(UIWindow *window) {
    if (window && window.windowScene && !window.hidden) return window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive && scene.activationState != UISceneActivationStateForegroundInactive) continue;
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w.hidden && w.windowLevel == UIWindowLevelNormal) return w;
        }
    }
    return window;
}

@interface NSObject (SGSymbolEffects)
+ (id)effect;
- (id)effectWithIterative;
+ (id)optionsWithRepeating;
- (id)optionsWithSpeed:(double)speed;
+ (id)replaceDownUpTransition;
- (void)addSymbolEffect:(id)effect options:(id)options animated:(BOOL)animated;
- (void)removeAllSymbolEffects;
- (void)setSymbolImage:(UIImage *)image withContentTransition:(id)transition;
@end

static UIFont *footnoteTabularFont(void) {
    UIFont *base = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    return [UIFont monospacedDigitSystemFontOfSize:base.pointSize weight:UIFontWeightRegular];
}

NSString *const SGNoticeWorking = @"waveform";

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void applySymbolToIcon(UIImageView *icon, NSString *symbol, NSString *previousSymbol, BOOL persistent, BOOL previousPersistent) {
    UIImage *img = [UIImage systemImageNamed:symbol];
    BOOL symbolChanged = !previousSymbol || ![previousSymbol isEqualToString:symbol];
    BOOL persistentChanged = persistent != previousPersistent;
    if (@available(iOS 17.0, *)) {
        Class transitionCls = NSClassFromString(@"NSSymbolReplaceContentTransition");
        if (previousSymbol && symbolChanged &&
            [transitionCls respondsToSelector:@selector(replaceDownUpTransition)] &&
            [icon respondsToSelector:@selector(setSymbolImage:withContentTransition:)]) {
            if ([icon respondsToSelector:@selector(removeAllSymbolEffects)]) [icon removeAllSymbolEffects];
            [icon setSymbolImage:img withContentTransition:[transitionCls replaceDownUpTransition]];
        } else if (symbolChanged) {
            icon.image = img;
        }
        if ([icon respondsToSelector:@selector(removeAllSymbolEffects)]) {
            if (persistent) {
                if (symbolChanged || persistentChanged) {
                    BOOL working = [symbol isEqualToString:SGNoticeWorking];
                    Class effectCls = NSClassFromString(working ? @"NSSymbolVariableColorEffect" : @"NSSymbolPulseEffect");
                    Class optsCls = NSClassFromString(@"NSSymbolEffectOptions");
                    if ([effectCls respondsToSelector:@selector(effect)] &&
                        [optsCls respondsToSelector:@selector(optionsWithRepeating)] &&
                        [icon respondsToSelector:@selector(addSymbolEffect:options:animated:)]) {
                        id opts = [optsCls optionsWithRepeating];
                        if ([opts respondsToSelector:@selector(optionsWithSpeed:)]) {
                            opts = [opts optionsWithSpeed:working ? 1 : 0.2];
                        }
                        id effect = [effectCls effect];
                        [icon addSymbolEffect:working ? [effect effectWithIterative] : effect options:opts animated:YES];
                    }
                }
            } else if (persistentChanged || symbolChanged) {
                [icon removeAllSymbolEffects];
            }
        }
    } else if (symbolChanged) {
        icon.image = img;
    }
}
#pragma clang diagnostic pop

// Seconds until it leaves. One that says what went wrong and what to do about it takes longer to read than an outcome.
static NSTimeInterval stayOf(NSString *detail, NSString *symbol) { return detail && ![symbol hasPrefix:@"exclamationmark"] ? 2.5 : 4; }

// The outcome as a glass capsule under the Dynamic Island, the way the system confirms an action.
// It materializes on a critically damped spring, leaves the way it came, and a tap or an upward
// swipe sends it off early. VoiceOver hears the same words.
@implementation SGAlbumQueueNotice {
    UIVisualEffectView *_glass;
    UIImageView *_icon;
    UILabel *_top;
    UILabel *_bottom;
    NSString *_symbol;
    CGFloat _restY;
    BOOL _leaving;
    BOOL _persistent;
    uint64_t _generation;
    void (^_action)(void);
    NSString *_spoken;
    NSString *_label;
    NSMutableArray<void (^)(NSString *)> *_whenLeft;
    NSString *_waitingTitle;      // the progress that came while an offer could be tapped, for when it leaves
    void (^_waiting)(void);
}
static __weak SGAlbumQueueNotice *sg_notice;

+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol {
    [self showIn:window title:title detail:detail symbol:symbol persistent:NO];
}

+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol persistent:(BOOL)persistent {
    [self showIn:window title:title detail:detail symbol:symbol persistent:persistent spoken:nil label:nil action:nil];
}

+ (void)showTitle:(NSString *)title detail:(NSString *)detail spoken:(NSString *)spoken symbol:(NSString *)symbol action:(void (^)(void))action {
    [self showIn:nil title:title detail:detail symbol:symbol persistent:NO spoken:spoken label:nil action:action];
}

+ (void)showTitle:(NSString *)title detail:(NSString *)detail label:(NSString *)label symbol:(NSString *)symbol action:(void (^)(void))action {
    [self showIn:nil title:title detail:detail symbol:symbol persistent:NO spoken:nil label:label action:action];
}

+ (BOOL)whenOfferLeaves:(void (^)(NSString *title))block {
    SGAlbumQueueNotice *notice = sg_notice;
    if (!notice.superview || notice->_leaving || !notice->_action) return NO;
    if (!notice->_whenLeft) notice->_whenLeft = [NSMutableArray array];
    [notice->_whenLeft addObject:block];
    return YES;
}

+ (BOOL)shows:(NSString *)title {
    SGAlbumQueueNotice *notice = sg_notice;
    return notice.superview && !notice->_leaving && [notice->_top.text isEqualToString:title];
}

+ (BOOL)showsWork {
    SGAlbumQueueNotice *notice = sg_notice;
    return notice.superview && !notice->_leaving && notice->_persistent;
}

+ (void)showIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol persistent:(BOOL)persistent
        spoken:(NSString *)spoken label:(NSString *)label action:(void (^)(void))action {
    window = activeWindow(window);
    if (!window) return;

    SGAlbumQueueNotice *existing = sg_notice;
    if (existing && !existing->_leaving && existing.superview) {
        // The next word of progress comes after the few seconds in which this one can be tapped.
        if (existing->_action && persistent) {
            existing->_waitingTitle = [title copy];
            existing->_waiting = ^{ [self showIn:nil title:title detail:detail symbol:symbol persistent:YES]; };
            return;
        }
        [existing take:action spoken:spoken label:label];
        [existing updateTitle:title detail:detail symbol:symbol persistent:persistent];
        return;
    }

    if (existing) existing->_waiting = nil;
    [existing leave:0];
    SGAlbumQueueNotice *notice = [[self alloc] initWithFrame:CGRectZero];
    notice.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [notice take:action spoken:spoken label:label];
    [notice buildIn:window title:title detail:detail symbol:symbol persistent:persistent];
    sg_notice = notice;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, notice.accessibilityLabel);

    if (!persistent) {
        [notice leaveAfter:[notice stay]];
    }
}

+ (void)hideTitled:(NSString *)title {
    SGAlbumQueueNotice *notice = sg_notice;
    if (!notice) return;
    if ([notice->_waitingTitle isEqualToString:title]) notice->_waiting = nil;
    if ([notice->_top.text isEqualToString:title]) [notice leave:0];
}

- (void)take:(void (^)(void))action spoken:(NSString *)spoken label:(NSString *)label {
    _action = [action copy];
    _spoken = [spoken copy];
    _label = [label copy];
    _waiting = nil;
}

- (NSTimeInterval)stay {
    if (!_action) return stayOf(_bottom.text, _symbol);
    return UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning() ? 20 : 6;
}

- (void)leaveAfter:(NSTimeInterval)seconds {
    uint64_t generation = _generation;
    __weak SGAlbumQueueNotice *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGAlbumQueueNotice *notice = weakSelf;
        if (!notice || notice->_generation != generation) return;
        if (notice->_action && notice.accessibilityElementIsFocused) [notice leaveAfter:5];
        else [notice leave:0];
    });
}

- (void)speak {
    NSString *detail = _spoken ?: _bottom.text;
    self.accessibilityLabel = _label ?: detail ? [NSString stringWithFormat:@"%@, %@", _top.text, detail] : _top.text;
    self.accessibilityTraits = _action ? UIAccessibilityTraitButton : UIAccessibilityTraitNone;
    self.accessibilityHint = _label ? nil : _action ? SGL(@"Plays from where you stopped.") : SGL(@"Double-tap to dismiss.");
}

// Hugs its words, up to a width that keeps a line short enough to read at a glance. Places what is in it and returns its frame.
- (CGRect)layIn:(UIWindow *)window {
    BOOL large = UIContentSizeCategoryIsAccessibilityCategory(window.traitCollection.preferredContentSizeCategory);
    // One line each beside the buttons at the top corners; larger text goes under them and wraps.
    _top.numberOfLines = _bottom.numberOfLines = !_action ? 0 : large ? 2 : 1;
    _top.adjustsFontSizeToFitWidth = _action && !large;
    _top.minimumScaleFactor = 0.8;
    _bottom.lineBreakMode = _action ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;   // the time at its end stays
    CGFloat maxWidth = MIN(window.bounds.size.width - (_action && !large ? 136 : 32), 380), iconSide = 28, pad = 18, gap = 10;
    CGFloat textMax = maxWidth - pad * 2 - iconSide - gap;
    CGSize topSize = [_top sizeThatFits:CGSizeMake(textMax, CGFLOAT_MAX)];
    CGSize bottomSize = _bottom.text ? [_bottom sizeThatFits:CGSizeMake(textMax, CGFLOAT_MAX)] : CGSizeZero;
    CGFloat textWidth = MIN(textMax, MAX(topSize.width, bottomSize.width));
    CGFloat textHeight = topSize.height + bottomSize.height;
    CGFloat height = MAX(50, textHeight + 24), width = pad * 2 + iconSide + gap + textWidth;
    _restY = window.safeAreaInsets.top + (_action && large ? 56 : 6);
    SGShapeGlass(_glass, 22, textHeight < 40);
    _icon.frame = CGRectMake(pad, (height - iconSide) / 2, iconSide, iconSide);
    CGFloat y = (height - textHeight) / 2;
    _top.frame = CGRectMake(pad + iconSide + gap, y, textWidth, topSize.height);
    _bottom.frame = CGRectMake(pad + iconSide + gap, y + topSize.height, textWidth, bottomSize.height);
    if (window.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) {
        for (UIView *view in @[_icon, _top, _bottom]) view.frame = CGRectOffset(view.frame, width - CGRectGetMinX(view.frame) - CGRectGetMaxX(view.frame), 0);
    }
    return CGRectMake((window.bounds.size.width - width) / 2, _restY, width, height);
}

- (void)updateTitle:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol persistent:(BOOL)persistent {
    _generation++;
    BOOL titleChanged = ![_top.text isEqualToString:title];
    BOOL previousPersistent = _persistent;
    _persistent = persistent;
    _top.text = title;
    _bottom.text = detail;
    _bottom.font = footnoteTabularFont();
    applySymbolToIcon(_icon, symbol, _symbol, persistent, previousPersistent);
    _symbol = [symbol copy];
    [self speak];
    if (titleChanged || !persistent) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self.accessibilityLabel);
    }

    UIWindow *window = self.window ?: activeWindow(nil);
    if (window) {
        [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.frame = [self layIn:window];
            self->_glass.frame = self.bounds;
        } completion:nil];
    }

    if (!persistent) {
        [self leaveAfter:[self stay]];
    }
}

- (void)buildIn:(UIWindow *)window title:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol persistent:(BOOL)persistent {
    _persistent = persistent;
    _generation++;
    _symbol = [symbol copy];
    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    _icon.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleBody scale:UIImageSymbolScaleMedium];
    _icon.tintColor = UIColor.labelColor;
    _icon.contentMode = UIViewContentModeCenter;
    applySymbolToIcon(_icon, symbol, nil, persistent, NO);
    _top = [UILabel new];
    _top.text = title;
    UIFont *subheadline = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _top.font = [UIFont systemFontOfSize:subheadline.pointSize weight:UIFontWeightSemibold];
    _top.textColor = UIColor.labelColor;
    _top.numberOfLines = 0;
    _top.textAlignment = detail ? NSTextAlignmentNatural : NSTextAlignmentCenter;
    _bottom = [UILabel new];
    _bottom.numberOfLines = 0;
    _bottom.text = detail;
    _bottom.font = footnoteTabularFont();
    // secondaryLabelColor reads under 3:1 on the tinted glass; this reads about 5.7:1.
    _bottom.textColor = [UIColor colorWithWhite:1 alpha:0.78];

    _glass = [[UIVisualEffectView alloc] initWithEffect:nil];
    _glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_glass];
    self.frame = [self layIn:window];
    _glass.frame = self.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    for (UIView *v in @[_icon, _top, _bottom]) [_glass.contentView addSubview:v];

    self.isAccessibilityElement = YES;
    [self speak];
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)]];
    [window addSubview:self];

    // Reduce Motion keeps the fade and drops the travel.
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    self.alpha = 0;
    self.transform = still ? CGAffineTransformIdentity : CGAffineTransformScale(CGAffineTransformMakeTranslation(0, -self.bounds.size.height), 0.9, 0.9);
    // Glass turns light over a light cover; the tint keeps it dark enough for white words.
    UIVisualEffect *effect = SGGlassEffect();
    if ([effect respondsToSelector:@selector(setTintColor:)]) [(id)effect setTintColor:[UIColor colorWithWhite:0 alpha:0.55]];
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.alpha = 1;
        self.transform = CGAffineTransformIdentity;
        self->_glass.effect = effect;
    } completion:nil];
}

- (void)tapped {
    void (^action)(void) = _leaving ? nil : _action;
    _action = nil;
    [self leave:0];
    if (!action) return;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    action();
}

// Follows the finger up, resists going down, and leaves on a flick or a short lift.
- (void)dragged:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan && _action) _generation++;   // held, it waits
    CGFloat dy = [pan translationInView:self.superview].y;
    if (pan.state == UIGestureRecognizerStateChanged) {
        self.transform = CGAffineTransformMakeTranslation(0, dy < 0 ? dy : dy / (1 + dy / 30));
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat velocity = [pan velocityInView:self.superview].y;
        if (dy < -16 || velocity < -300) {
            [self leave:velocity];
        } else {
            if (_action) [self leaveAfter:[self stay]];
            [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
                self.transform = CGAffineTransformIdentity;
            } completion:nil];
        }
    }
}

- (BOOL)accessibilityActivate {
    [self tapped];
    return YES;
}

- (BOOL)accessibilityPerformEscape {
    [self leave:0];
    return YES;
}

- (void)leave:(CGFloat)velocity {
    if (_leaving) return;
    _leaving = YES;
    _generation++;
    BOOL still = UIAccessibilityIsReduceMotionEnabled();
    CGFloat distance = self.frame.origin.y + self.bounds.size.height;
    CGFloat spring = distance > 0 && velocity < 0 ? -velocity / distance : 0;
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:1 initialSpringVelocity:spring options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.alpha = 0;
        if (!still) self.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, -distance), 0.9, 0.9);
        self->_glass.effect = nil;
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
        for (void (^block)(NSString *) in self->_whenLeft) block(self->_top.text);
        if (self->_waiting) self->_waiting();
    }];
}
@end

@interface SGAlbumQueueRow : UIControl
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, weak) UIViewController *menu;
@end
@implementation SGAlbumQueueRow {
    UILabel *_title;
    UIImageView *_icon;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _title = [UILabel new];
    _title.text = SGL(@"Add to Queue");
    _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _title.adjustsFontForContentSizeCategory = YES;
    _title.textColor = UIColor.whiteColor;
    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"text.line.last.and.arrowtriangle.forward"]];
    _icon.tintColor = [UIColor colorWithWhite:1 alpha:0.65];
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    for (UIView *v in @[_title, _icon]) { v.userInteractionEnabled = NO; [self addSubview:v]; }
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = SGL(@"Add to Queue");
    self.accessibilityIdentifier = @"spotifyglass.albumQueue";
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(addAlbum) forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.bounds.size.height, w = self.bounds.size.width;
    _icon.frame = CGRectMake(16, (h - 24) / 2, 24, 24);
    _title.frame = CGRectMake(56, 0, MAX(0, w - 72), h);
    if (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) {
        for (UIView *view in @[_icon, _title]) view.frame = CGRectOffset(view.frame, w - CGRectGetMinX(view.frame) - CGRectGetMaxX(view.frame), 0);
    }
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.08 : 0];
}
- (void)addAlbum {
    self.enabled = NO;
    UIViewController *menu = self.menu;
    // The app's own window: the redesign presents the menu from a window of the mod's that drops under the app's
    // once the menu is gone, which would hide the notice.
    UIWindow *window;
    for (UIWindow *w in menu.viewIfLoaded.window.windowScene.windows) {
        if (!w.hidden && w.windowLevel == UIWindowLevelNormal) { window = w; break; }
    }
    NSString *uri = self.uri;
    [menu dismissViewControllerAnimated:YES completion:nil];
    SGAlbumQueueAdd(uri, ^(NSUInteger count, NSString *error) {
        if (error) {
            [SGAlbumQueueNotice showIn:window title:error detail:nil symbol:@"exclamationmark.circle"];
        } else {
            NSString *songs = [NSString stringWithFormat:count == 1 ? SGL(@"%lu song") : SGL(@"%lu songs"), (unsigned long)count];
            [SGAlbumQueueNotice showIn:window title:SGL(@"Added to Queue") detail:songs symbol:@"text.line.last.and.arrowtriangle.forward"];
        }
    });
}
@end

void SGAlbumQueueInstall(UIViewController *menu) {
    NSString *uri = objc_getAssociatedObject(menu, &kURIKey);
    if (!uri) return;
    UITableView *table = tableIn(menu.viewIfLoaded, 0);
    if (table.bounds.size.width <= 0) return;
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    // Wait for Spotify's rows, so its own queue row wins whenever it is present. Decided once per menu,
    // because the scan asks the data source for cells it never shows.
    if (!rows) return;
    NSNumber *native = objc_getAssociatedObject(menu, &kNativeKey);
    if (!native) {
        native = @(hasNativeQueueRow(table));
        objc_setAssociatedObject(menu, &kNativeKey, native, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (native.boolValue) return;
    SGAlbumQueueRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (!row) {
        row = [[SGAlbumQueueRow alloc] initWithFrame:CGRectZero];
        row.menu = menu;
        objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGLog(@"album queue: row offered");
    }
    row.uri = uri;
    CGFloat height = MAX(56, [UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight + 24);
    CGFloat width = table.bounds.size.width;
    UIView *existing = table.tableFooterView;
    if (existing == row) {
        if (!CGSizeEqualToSize(row.bounds.size, CGSizeMake(width, height))) {
            [UIView performWithoutAnimation:^{
                row.frame = CGRectMake(0, 0, width, height);
                table.tableFooterView = row;
                [table invalidateIntrinsicContentSize];
                [table layoutIfNeeded];
            }];
        }
        return;
    }
    if (existing && ![existing isKindOfClass:UIControl.class] && [existing.subviews containsObject:row]) return;
    if (existing && existing.bounds.size.height > 0) {
        NSArray<UIView *> *existingRows = [existing isKindOfClass:UIControl.class] ? @[existing] : [existing.subviews copy];
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, existing.bounds.size.height + height)];
        container.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        CGFloat y = 0;
        row.frame = CGRectMake(0, y, width, height);
        y += height;
        [container addSubview:row];
        for (UIView *sub in existingRows) {
            if (sub == row) continue;
            sub.frame = CGRectMake(0, y, width, sub.bounds.size.height);
            y += sub.bounds.size.height;
            [container addSubview:sub];
        }
        container.frame = CGRectMake(0, 0, width, y);
        [UIView performWithoutAnimation:^{
            table.tableFooterView = container;
            [table invalidateIntrinsicContentSize];
            [table layoutIfNeeded];
        }];
        return;
    }
    [UIView performWithoutAnimation:^{
        row.frame = CGRectMake(0, 0, width, height);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
        [table layoutIfNeeded];
    }];
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewWillAppear:(BOOL)animated {
    // Only the first appearance takes the marker; coming back from a page pushed in the sheet keeps the row.
    if (!objc_getAssociatedObject(self, &kSeenKey)) {
        objc_setAssociatedObject(self, &kSeenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSString *uri = CACurrentMediaTime() - sg_markedAt <= 1.5 ? sg_pending : nil;
        sg_pending = nil;
        if (uri) {
            objc_setAssociatedObject(self, &kURIKey, uri, OBJC_ASSOCIATION_COPY_NONATOMIC);
            SGAlbumQueueInstall((UIViewController *)self);
        }
    }
    %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    SGAlbumQueueInstall((UIViewController *)self);
}
%end
%ctor {
    if (!SGHidden(SGKeyFakePremium)) return;
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController",
                       kPageClass,
                       @"SPTPlayerQueueWrapperImpl", @"SPTPlayerTrack"]);
}
