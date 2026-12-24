#import "SGRSearchDock.h"
#import "SGRKit.h"
#import "Core/SGCore.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Navbar/TabBarColor.h"

static const CGFloat kHeight = 48, kGap = 8, kMargin = 8;
static char kFieldPane, kClosePane, kFieldDim, kCloseDim;
static CGRect sg_keyboardFrame;
static CFTimeInterval sg_keyboardBegan;
static NSTimeInterval sg_keyboardDuration;
static UIViewAnimationOptions sg_keyboardCurve;
static __weak SGRSearchDock *sg_visibleDock;
static __weak SGRSearchDock *sg_libraryDock;

CGFloat SGRSearchKeyboardOverlap(UIWindow *window, CGRect keyboard) {
    if (CGRectIsEmpty(keyboard) || CGRectGetMaxY(keyboard) < CGRectGetMaxY(window.bounds) - 1 ||
        CGRectGetWidth(keyboard) < CGRectGetWidth(window.bounds) / 2 ||
        CGRectGetMinY(keyboard) <= window.safeAreaInsets.top) return 0;
    return MAX(0, CGRectGetMaxY(window.bounds) - window.safeAreaInsets.bottom - CGRectGetMinY(keyboard));
}

static CGFloat keyboardOverlap(UIWindow *window) {
    return SGRSearchKeyboardOverlap(window, [window convertRect:sg_keyboardFrame fromCoordinateSpace:window.screen.coordinateSpace]);
}

CGRect SGRSearchParkedSlot(UIWindow *window, CGRect last) {
    if (!window) return CGRectNull;
    CGRect slot = SGRSearchTabBarSlot(window);
    if (!CGRectIsNull(slot)) return slot;
    if (!CGRectIsEmpty(last) && CGRectContainsRect(window.bounds, last)) return last;
    CGRect safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGFloat left = CGRectGetMinX(safe) + 20 + kHeight + kGap;
    return CGRectMake(left, CGRectGetMaxY(safe) - kGap - kHeight, MAX(80, CGRectGetMaxX(safe) - 20 - left), kHeight);
}

@interface SGRSearchDock ()
@property (nonatomic, strong) NSLayoutConstraint *bottom, *parkedTop;
@property (nonatomic) BOOL pullEntering;
@property (nonatomic) CGFloat pullStartWidth;
@property (nonatomic) BOOL playlistKeyboardParking, softwareKeyboardSeen;
@property (nonatomic, weak) UIView *playlistPage;
@property (nonatomic) CGRect parkedSlot;
@property (nonatomic, readwrite, getter=isKeyboardParked) BOOL keyboardParked;
- (void)moveKeyboardTo:(CGFloat)constant overlap:(CGFloat)overlap duration:(NSTimeInterval)duration curve:(UIViewAnimationOptions)curve;
- (void)enableKeyboardParkingForPage:(UIView *)page parkWithoutKeyboard:(BOOL)park;
- (CGRect)playlistParkedSlot;
- (void)reconcilePlaylistTabBarSlot;
- (BOOL)applyParkedSlot:(CGRect)slot;
@property (nonatomic, weak) UIView *pullPreview;
@property (nonatomic, copy) void (^pullHandoff)(void);
- (void)liftPullTo:(CGFloat)constant duration:(NSTimeInterval)duration curve:(UIViewAnimationOptions)curve;
- (void)restoreFieldWithVerticalDismissal:(BOOL)vertical;
- (void)refreshNativeClear;
- (void)restoreNativeClear;
- (void)searchTextChanged:(UITextField *)field;
@end

static BOOL dockPageVisible(SGRSearchDock *dock) {
    if (!dock.playlistKeyboardParking || !dock.window || dock.playlistPage.window != dock.window) return NO;
    for (UIView *v = dock.playlistPage; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return NO;
    }
    return YES;
}

static BOOL localDockActive(void) {
    // Library's search is a UIView inside the library controller, rather
    // than a separately pushed controller. A retained, hidden tab must not
    // leave its window-level dock visible over another page.
    SGRSearchDock *library = sg_libraryDock;
    BOOL libraryVisible = dockPageVisible(library);
    SGRSearchDock *dock = sg_visibleDock;
    if (!dockPageVisible(dock) && libraryVisible) {
        sg_visibleDock = library;
        dock = library;
    }
    if (library) {
        BOOL hidden = !libraryVisible || dock != library;
        if (library.hidden != hidden) library.hidden = hidden;
    }
    return dockPageVisible(dock);
}

static void reconcileLocalDock(void) {
    if (!localDockActive()) return;
    SGRSearchDock *dock = sg_visibleDock;
    if (dock == sg_libraryDock && !dock.keyboardParked && keyboardOverlap(dock.window) <= 1 && dock.softwareKeyboardSeen)
        [dock moveKeyboardTo:-kGap overlap:0 duration:0 curve:UIViewAnimationOptionCurveEaseInOut];
    [dock reconcilePlaylistTabBarSlot];
}


@implementation SGRSearchDock {
    __weak UIView *_parent;
    UITextField *_field;
    UIView *_capsule;
    UIButton *_close;
    void (^_closeAction)(void);
    NSArray<NSLayoutConstraint *> *_originConstraints;
    CGRect _originFrame;
    NSUInteger _originIndex;
    UIViewAutoresizing _originMask;
    BOOL _originTranslates;
    BOOL _addedMagnifier;
    BOOL _closeSeparated;
    CGFloat _originAlpha;
    __weak UIButton *_styledClear;
    UIImage *_nativeClearImage, *_clearGlyph;
    UIColor *_nativeClearTint;
    CGAffineTransform _nativeClearTransform;
    UITextFieldViewMode _originLeftMode, _originClearMode;
    __weak UIView *_nativeGlass;
    CGFloat _nativeGlassAlpha;
}

+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close {
    return [self showField:field close:close fromPreview:nil];
}

+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close fromPreview:(UIView *)preview {
    return [self showField:field close:close fromPreview:preview handoff:nil];
}

+ (instancetype)showField:(UITextField *)field close:(void (^)(void))close fromPreview:(UIView *)preview
                  handoff:(void (^)(void))handoff {
    UIWindow *window = field.window;
    UIView *parent = field.superview;
    if (!window || !parent || window.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact) return nil;
    SGRSearchDock *dock = [self new];
    dock.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    dock->_parent = parent;
    dock->_field = field;
    dock->_originFrame = field.frame;
    dock->_originAlpha = field.alpha;
    dock->_originIndex = [parent.subviews indexOfObjectIdenticalTo:field];
    dock->_originTranslates = field.translatesAutoresizingMaskIntoConstraints;
    dock->_originMask = field.autoresizingMask;
    dock->_closeAction = close;
    dock->_originLeftMode = field.leftViewMode;
    dock->_originClearMode = field.clearButtonMode;
    if (field.clearButtonMode == UITextFieldViewModeNever) field.clearButtonMode = UITextFieldViewModeWhileEditing;
    if (!field.leftView) {
        UIImage *glyph = [UIImage systemImageNamed:@"magnifyingglass" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium]];
        UIImageView *icon = [[UIImageView alloc] initWithImage:glyph];
        icon.frame = CGRectMake(0, 0, 28, 20);
        icon.contentMode = UIViewContentModeLeft;
        icon.tintColor = UIColor.whiteColor;
        field.leftView = icon;
        field.leftViewMode = UITextFieldViewModeAlways;
        dock->_addedMagnifier = YES;
    }
    // From iOS 26 the Library's field holds a glass pane of Spotify's (LiquidGlass.SearchBarView), which showed as a
    // second, smaller capsule on the dock's.
    for (UIView *child in field.subviews) {
        if (![child isKindOfClass:UIVisualEffectView.class]) continue;
        dock->_nativeGlass = child;
        dock->_nativeGlassAlpha = child.alpha;
        [UIView performWithoutAnimation:^{ child.alpha = 0; }];
        break;
    }
    NSMutableArray *constraints = [NSMutableArray new];
    for (UIView *ancestor = parent; ancestor; ancestor = ancestor.superview) {
        for (NSLayoutConstraint *constraint in ancestor.constraints) {
            if (constraint.active && (constraint.firstItem == field || constraint.secondItem == field) &&
                ![constraint isKindOfClass:NSClassFromString(@"NSAutoresizingMaskLayoutConstraint")]) {
                [constraints addObject:constraint];
            }
        }
        if (ancestor == window) break;
    }
    dock->_originConstraints = constraints;
    CGRect safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGRect origin = [field convertRect:field.bounds toView:window];
    CGFloat overlap = keyboardOverlap(window);
    dock.softwareKeyboardSeen = overlap > 1;
    dock.frame = CGRectMake(CGRectGetMinX(safe) + kMargin, CGRectGetMaxY(safe) - kHeight - kGap - (preview && preview.window == window && !SGRReduceMotion() ? 0 : overlap),
                            CGRectGetWidth(safe) - 2 * kMargin, kHeight);
    dock->_capsule = [UIView new];
    [dock addSubview:dock->_capsule];
    dock->_close = [UIButton buttonWithType:UIButtonTypeSystem];
    [dock->_close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:
                            [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]]
                  forState:UIControlStateNormal];
    dock->_close.tintColor = UIColor.whiteColor;
    dock->_close.accessibilityLabel = NSLocalizedString(@"Cancel", nil);
    [dock->_close addTarget:dock action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [dock addSubview:dock->_close];
    BOOL focused = field.isFirstResponder;
    BOOL fromPull = preview && preview.window == window;
    // The full-width pull preview has no reserved Cancel slot. Start the
    // real dock with the same silhouette; detach Close only on handoff.
    dock->_closeSeparated = !fromPull || SGRReduceMotion();
    dock.pullEntering = fromPull && !SGRReduceMotion();
    dock.pullPreview = fromPull ? preview : nil;
    if (dock.pullEntering) {
        CALayer *visible = preview.layer.presentationLayer;
        CGRect frame = visible ? visible.frame : preview.frame;
        dock.pullStartWidth = CGRectGetWidth(frame);
        dock->_capsule.alpha = 0;
    }
    dock.pullHandoff = dock.pullEntering ? handoff : nil;
    dock->_close.alpha = dock->_closeSeparated ? 1 : 0;
    dock->_close.userInteractionEnabled = dock->_closeSeparated;
    dock->_close.accessibilityElementsHidden = !dock->_closeSeparated;
    [window addSubview:dock];
    dock.translatesAutoresizingMaskIntoConstraints = NO;
    dock.bottom = [dock.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor
                                                   constant: dock.pullEntering ? -kGap : -kGap - overlap];
    dock.parkedTop = [dock.topAnchor constraintEqualToAnchor:window.topAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [dock.leadingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:kMargin],
        [dock.trailingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-kMargin],
        [dock.heightAnchor constraintEqualToConstant:kHeight],
        dock.bottom,
    ]];
    [NSLayoutConstraint deactivateConstraints:constraints];
    [dock->_capsule addSubview:field];
    // UIKit can stage its original search bar at zero alpha during presentation.
    // The dock animates its own visibility and restores the original alpha on exit.
    field.alpha = 1;
    field.translatesAutoresizingMaskIntoConstraints = YES;
    field.autoresizingMask = UIViewAutoresizingNone;
    sg_visibleDock = dock;
    [field addTarget:dock action:@selector(searchTextChanged:) forControlEvents:UIControlEventEditingChanged];
    [dock setNeedsLayout];
    [dock layoutIfNeeded];
    if (dock.pullEntering) {
        // Both layers start at the full-width preview's resting position.
        // The keyboard notification owns the single width/Y/close animation.
        dock->_field.alpha = 0;
        [dock->_capsule setNeedsLayout];
        [window layoutIfNeeded];
        [dock layoutIfNeeded];
        if (preview.superview == window) [window bringSubviewToFront:preview];
        if ((focused || fromPull) && !field.isFirstResponder) [field becomeFirstResponder];
        if (dock.pullEntering && keyboardOverlap(window) > 1) {
            NSTimeInterval remaining = sg_keyboardDuration - (CACurrentMediaTime() - sg_keyboardBegan);
            [dock liftPullTo:-kGap-keyboardOverlap(window) duration:remaining > 0.02 ? remaining : 0.18 curve:sg_keyboardCurve];
        }
        __weak SGRSearchDock *weakDock = dock;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRSearchDock *live = weakDock;
            if (live.pullEntering && live.window) [live liftPullTo:-kGap-keyboardOverlap(live.window) duration:0.25 curve:UIViewAnimationOptionCurveEaseInOut];
        });
    } else {
        if ((focused || fromPull) && !field.isFirstResponder) [field becomeFirstResponder];
        if (fromPull) {
            preview.alpha = 0;
            if (handoff) dispatch_async(dispatch_get_main_queue(), handoff);
            else [preview removeFromSuperview];
        } else if (!SGRReduceMotion()) {
            CGFloat dy = CGRectGetMidY(origin) - CGRectGetMidY(dock.frame);
            dock.transform = CGAffineTransformMakeTranslation(0, MAX(-24, MIN(24, dy)));
            dock.alpha = 0;
            [UIView animateWithDuration:0.23 delay:0 options:UIViewAnimationOptionCurveEaseOut |
                UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
                    dock.transform = CGAffineTransformIdentity; dock.alpha = 1;
                } completion:nil];
        }
    }
    return dock;
}

void SGRStyleSearchPullHint(UIView *hint, const void *paneKey, const void *dimKey) {
    if (SGBelowiOS26()) {
        UIView *glass = SGRGlassFillBox(hint, paneKey, YES);
        SGRDarkenGlass(glass, dimKey, CGRectGetHeight(hint.bounds) / 2, SGUseLegacyGlass() ? 0.63 : SGRBarDim);
    } else {
        SGRGlassCapsuleInside(hint, paneKey, hint.bounds.size, NO);
    }
}

void SGRLayoutSearchPullHint(UIView *hint, UIImageView *glyph, UILabel *label, CGRect frame, BOOL expanded,
                             const void *paneKey, const void *dimKey) {
    hint.frame = frame;
    SGRStyleSearchPullHint(hint, paneKey, dimKey);
    CGFloat width = CGRectGetWidth(frame), height = CGRectGetHeight(frame);
    glyph.frame = CGRectMake(expanded ? 0 : (width - 48) / 2, 0, 48, height);
    label.frame = CGRectMake(42, 0, MAX(0, width - 54), height);
    label.alpha = expanded ? 1 : 0;
}

static void stylePane(UIView *host, const void *paneKey, const void *dimKey) {
    UIView *glass = SGGlassFor(host, paneKey);
    SGRTintBarGlass(glass);
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = host.bounds;
    CGFloat radius = CGRectGetHeight(host.bounds) / 2;
    SGShapeGlass(glass, radius, YES);
    if (SGBelowiOS26()) {
        SGRDarkenGlass(glass, dimKey, radius, SGUseLegacyGlass() ? 0.63 : SGRBarDim);
        SGRGlassSetFilm(glass, YES, radius);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat capsuleWidth = self.pullEntering && self.pullStartWidth > 0 ? MIN(width, self.pullStartWidth) : MAX(0, width - (_closeSeparated ? kHeight + kGap : 0));
    CGRect capsuleFrame = CGRectMake(self.pullEntering ? (width-capsuleWidth)/2 : 0, 0, capsuleWidth, kHeight);
    CGRect parkedClose = CGRectNull;
    if (self.keyboardParked && self.window) {
        CGRect slot = [self convertRect:[self playlistParkedSlot] fromView:self.window];
        if (!CGRectIsNull(slot) && CGRectGetWidth(slot) > kHeight+kGap+80) {
            capsuleFrame = CGRectMake(CGRectGetMinX(slot), 0, CGRectGetWidth(slot)-kHeight-kGap, kHeight);
            parkedClose = CGRectMake(CGRectGetMaxX(slot)-kHeight, 0, kHeight, kHeight);
        }
    }
    _capsule.frame = capsuleFrame;
    CGFloat diameter = _closeSeparated ? kHeight : 34;
    CGFloat x = _closeSeparated ? width - kHeight : (width - diameter) / 2;
    _close.frame = CGRectIsNull(parkedClose) ? CGRectMake(x, (kHeight - diameter) / 2, diameter, diameter) : parkedClose;
    _field.frame = CGRectInset(_capsule.bounds, 12, 0);
    stylePane(_capsule, &kFieldPane, &kFieldDim);
    stylePane(_close, &kClosePane, &kCloseDim);
    [self refreshNativeClear];
    if (self.geometryChanged) self.geometryChanged();
}

- (void)liftPullTo:(CGFloat)constant duration:(NSTimeInterval)duration curve:(UIViewAnimationOptions)curve {
    if (!self.pullEntering || !_field || !self.window) return;
    UIWindow *window = self.window;
    UIView *preview = self.pullPreview;
    // Freeze the presentation frame of the already moving preview, not its
    // final model frame. A fast release can arrive halfway through expansion.
    if (preview.superview == window) {
        CALayer *visible = preview.layer.presentationLayer;
        CGRect frame = visible ? visible.frame : preview.frame;
        if (!CGRectIsEmpty(frame)) {
            [UIView performWithoutAnimation:^{
                [preview.layer removeAllAnimations];
                preview.frame = frame;
                self.pullStartWidth = CGRectGetWidth(frame);
                [self setNeedsLayout]; [self layoutIfNeeded];
            }];
        }
    }
    void (^handoff)(void) = self.pullHandoff; self.pullHandoff = nil;
    [window layoutIfNeeded]; [self layoutIfNeeded];
    self.pullEntering = NO;
    self.bottom.constant = constant;
    _closeSeparated = YES;
    [UIView animateWithDuration:MAX(0.01,duration) delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction animations:^{
            [window layoutIfNeeded]; [self setNeedsLayout]; [self layoutIfNeeded];
            self->_capsule.alpha = 1; self->_field.alpha = 1; self->_close.alpha = 1;
            if (preview.superview == window) preview.frame = [self->_capsule convertRect:self->_capsule.bounds toView:window];
            preview.alpha = 0;
        } completion:^(__unused BOOL finished) {
            if (self->_field && self.window) {
                self->_close.userInteractionEnabled = YES;
                self->_close.accessibilityElementsHidden = NO;
            }
            if (!handoff) [preview removeFromSuperview];
        }];
    if (handoff) dispatch_async(dispatch_get_main_queue(), handoff);
}

- (void)enablePlaylistKeyboardParkingForPage:(UIView *)page {
    [self enableKeyboardParkingForPage:page parkWithoutKeyboard:YES];
}

- (void)enableLibraryKeyboardParkingForPage:(UIView *)page restoring:(BOOL)restoring {
    sg_libraryDock = self;
    [self enableKeyboardParkingForPage:page parkWithoutKeyboard:restoring];
}

- (void)enableKeyboardParkingForPage:(UIView *)page parkWithoutKeyboard:(BOOL)park {
    if (self.playlistKeyboardParking || !self.window) return;
    self.playlistKeyboardParking = YES;
    self.playlistPage = page;
    // Search results and the bar now share the same presentation state.
    // Invalidate queued minimize requests before asking for the search row.
    SGRSetTabBarMinimized(NO, NO);
    SGRRefreshSearchPresentation();
    if (park && !self.pullEntering && !_field.isFirstResponder && keyboardOverlap(self.window) <= 1) {
        self.softwareKeyboardSeen = YES;
        [self moveKeyboardTo:-kGap overlap:0 duration:0 curve:UIViewAnimationOptionCurveEaseInOut];
    }
    [self setNeedsLayout];
}

- (CGRect)playlistParkedSlot {
    return SGRSearchParkedSlot(self.window, self.parkedSlot);
}

- (BOOL)applyParkedSlot:(CGRect)slot {
    if (!self.window || !self.parkedTop || CGRectIsNull(slot)) return NO;
    CGFloat top = CGRectGetMinY(slot)-CGRectGetMinY(self.window.bounds);
    BOOL changed = !self.parkedTop.active || fabs(self.parkedTop.constant-top) > 0.1;
    if (changed) {
        self.parkedTop.constant = top;
        self.bottom.active = NO;
        self.parkedTop.active = YES;
    }
    return changed;
}

- (void)reconcilePlaylistTabBarSlot {
    UIWindow *window = self.window;
    if (!window) return;
    CGRect slot = SGRSearchTabBarSlot(window);
    if (CGRectIsNull(slot)) return;
    BOOL changed = !CGRectEqualToRect(slot, self.parkedSlot);
    self.parkedSlot = slot;
    if (!self.keyboardParked) return;
    changed = [self applyParkedSlot:slot] || changed;
    if (changed) { [window setNeedsLayout]; [self setNeedsLayout]; }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    // The parked input occupies the trailing search slot, not the leading
    // tab's touch target. Do not intercept taps outside its actual capsule.
    if (self.keyboardParked && !CGRectContainsPoint(_capsule.frame, point) && !CGRectContainsPoint(_close.frame, point)) return nil;
    return [super hitTest:point withEvent:event];
}

- (void)moveKeyboardTo:(CGFloat)constant overlap:(CGFloat)overlap duration:(NSTimeInterval)duration curve:(UIViewAnimationOptions)curve {
    UIWindow *window = self.window;
    if (!window || !_field) return;
    if (overlap > 1) self.softwareKeyboardSeen = YES;
    if (self.pullEntering) {
        if (overlap > 0) [self liftPullTo:constant duration:duration curve:curve];
        return;
    }
    BOOL park = self.playlistKeyboardParking && self.softwareKeyboardSeen && overlap <= 1;
    if (self.keyboardParked == park && (park ? self.parkedTop.active :
        (self.bottom.active && fabs(self.bottom.constant-constant) < 0.1))) return;
    [window layoutIfNeeded];
    _close.userInteractionEnabled = YES;
    _close.accessibilityElementsHidden = NO;
    [UIView animateWithDuration:SGRReduceMotion() ? 0 : duration delay:0
        options:curve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.keyboardParked = park;
        if (park) [self applyParkedSlot:[self playlistParkedSlot]];
        else {
            self.parkedTop.active = NO;
            self.bottom.constant = constant;
            self.bottom.active = YES;
        }
        self->_closeSeparated = YES;
        self->_close.alpha = 1;
        [self setNeedsLayout]; [window layoutIfNeeded]; [self layoutIfNeeded];
    } completion:nil];
}

- (void)searchTextChanged:(UITextField *)field {
    if (field == _field) [self setNeedsLayout];
}

// Keep UIKit's own clear control, hit target and delegate callbacks. The
// native _UITextFieldClearButton was observed in the focused playlist dump.
- (void)refreshNativeClear {
    if (!_field) return;
    UIButton *clear = nil;
    for (UIView *child in _field.subviews) {
        if ([child isKindOfClass:UIButton.class] &&
            SGClassIs(child.class, @"_UITextFieldClearButton")) {
            clear = (UIButton *)child;
            break;
        }
    }
    if (_styledClear != clear) {
        [self restoreNativeClear];
        if (!clear) return;
        _styledClear = clear;
        _nativeClearImage = [clear imageForState:UIControlStateNormal];
        _nativeClearTint = clear.tintColor;
        _nativeClearTransform = clear.imageView.transform;
    }
    if (!clear) return;
    if (!_clearGlyph) {
        _clearGlyph = [[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium]]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    if (![clear imageForState:UIControlStateNormal] || [clear imageForState:UIControlStateNormal] != _clearGlyph)
        [clear setImage:_clearGlyph forState:UIControlStateNormal];
    UIColor *tint = [UIColor colorWithWhite:1 alpha:0.60];
    if (![clear.tintColor isEqual:tint]) clear.tintColor = tint;
    CGAffineTransform transform = _nativeClearTransform;
    if (!CGAffineTransformEqualToTransform(clear.imageView.transform, transform)) clear.imageView.transform = transform;
}

- (void)restoreNativeClear {
    UIButton *clear = _styledClear;
    if (clear) {
        if ([clear imageForState:UIControlStateNormal] == _clearGlyph)
            [clear setImage:_nativeClearImage forState:UIControlStateNormal];
        clear.tintColor = _nativeClearTint;
        clear.imageView.transform = _nativeClearTransform;
    }
    _styledClear = nil;
    _nativeClearImage = nil;
    _nativeClearTint = nil;
}

- (CGFloat)bottomClearanceForView:(UIView *)view {
    UIWindow *window = self.window;
    if (!window || view.window != window) return 0;
    CGRect frame = [view convertRect:view.bounds toView:window];
    CGFloat top = self.parkedTop.active ? CGRectGetMinY([self playlistParkedSlot]) :
        CGRectGetMaxY(window.bounds) - window.safeAreaInsets.bottom + self.bottom.constant - kHeight;
    return MAX(0, CGRectGetMaxY(frame) - top + kGap);
}

- (void)closeTapped { if (_closeAction) _closeAction(); }

- (void)restoreField { [self restoreFieldWithVerticalDismissal:NO]; }
- (void)restoreFieldVertically { [self restoreFieldWithVerticalDismissal:YES]; }

- (void)restoreFieldWithVerticalDismissal:(BOOL)vertical {
    UITextField *field = _field;
    if (!field) return;
    self.pullEntering = NO;
    self.pullHandoff = nil;
    UIWindow *window = self.window;
    BOOL animate = vertical && window && !SGRReduceMotion();
    // Keep a visual copy while restoring the real input to Spotify and
    // resigning the keyboard. Only the playlist uses this vertical exit.
    UIView *fieldSnapshot = animate ? [field snapshotViewAfterScreenUpdates:NO] : nil;
    if (fieldSnapshot) {
        fieldSnapshot.frame = field.frame;
        fieldSnapshot.userInteractionEnabled = NO;
        [_capsule addSubview:fieldSnapshot];
    }
    field.alpha = _originAlpha;
    _nativeGlass.alpha = _nativeGlassAlpha;
    [self restoreNativeClear];
    [field removeTarget:self action:@selector(searchTextChanged:) forControlEvents:UIControlEventEditingChanged];
    _field = nil;
    BOOL wasPlaylist = self.playlistKeyboardParking;
    self.playlistKeyboardParking = NO;
    self.geometryChanged = nil;
    if (sg_libraryDock == self) sg_libraryDock = nil;
    if (sg_visibleDock == self) sg_visibleDock = nil;
    if (wasPlaylist) {
        SGRSetTabBarMinimized(NO, NO);
        SGRRefreshSearchPresentation();
    }
    field.clearButtonMode = _originClearMode;
    if (_addedMagnifier) {
        field.leftView = nil;
        field.leftViewMode = _originLeftMode;
    }
    if (field.superview == _capsule) {
        [field resignFirstResponder];
        UIView *parent = _parent;
        if (parent) {
            [parent insertSubview:field atIndex:MIN(_originIndex, parent.subviews.count)];
            field.translatesAutoresizingMaskIntoConstraints = _originTranslates;
            field.autoresizingMask = _originMask;
            field.frame = _originFrame;
            [NSLayoutConstraint activateConstraints:_originConstraints];
        } else {
            [field removeFromSuperview];
        }
    }
    if (!animate) { [self removeFromSuperview]; return; }
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    // Translate the whole dock down with the keyboard rather than closing
    // toward a horizontal slot. Its width and corner radii stay unchanged.
    CGFloat y = MAX(48, CGRectGetMaxY(window.bounds) - CGRectGetMinY(self.frame) + 8);
    [UIView animateWithDuration:0.28 delay:0
        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{
            self.transform = CGAffineTransformMakeTranslation(0, y);
            self.alpha = 0;
        } completion:^(__unused BOOL finished) { [self removeFromSuperview]; }];
}
@end

static void updateKeyboard(NSNotification *note) {
    sg_keyboardFrame = [note.name isEqualToString:UIKeyboardWillHideNotification] ? CGRectZero :
        [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    sg_keyboardBegan = CACurrentMediaTime();
    sg_keyboardDuration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    sg_keyboardCurve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    SGRSearchDock *dock = sg_visibleDock;
    UIWindow *window = dock.window;
    if (!window || (dock == sg_libraryDock && !dockPageVisible(dock))) return;
    CGFloat overlap = keyboardOverlap(window);
    CGFloat constant = -kGap - overlap;
    [dock moveKeyboardTo:constant overlap:overlap duration:sg_keyboardDuration curve:sg_keyboardCurve];
}

void SGRSearchDockInstall(void) {
    SGRRegisterLocalSearchDock(localDockActive, reconcileLocalDock);
    for (NSNotificationName name in @[UIKeyboardWillChangeFrameNotification, UIKeyboardWillHideNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (NSThread.isMainThread) updateKeyboard(note);
            else dispatch_async(dispatch_get_main_queue(), ^{ updateKeyboard(note); });
        }];
    }
}
