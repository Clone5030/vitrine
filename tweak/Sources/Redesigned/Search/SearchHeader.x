// Search redesign, iOS < 26: the header of the results page, the one that holds the field once something is typed
// and sent with return (and the recents under it). Spotify draws it as a flat #1F1F1F backing with a grey capsule
// for the field and grey capsules for the chips. Here the backing goes and nothing stands in its place: the field
// and Cancel are glass capsules floating over the page and the chips are glass the way the Library's are
// (Library/LibraryHeader.x takes them: it answers to this row's identifier too).
//
// Tree: Search_FeatureImpl.HeaderViewController's view is a plain UIView 390x143 bg=#1F1F1F,
// holding at {0, 47} a 96pt UIView with a vertical UIStackView of
//
//     a 32pt row   MultilineSearchBarContainer (id=SearchBarSearch) > UIView 358x32 > the field's fill, a plain
//                  UIView 304x32 bg=#FFFFFF@0.10 r=16 clips holding the text view and the clear button, and
//                  the Cancel button beside it
//     a 40pt row   id=Components.UI.FiltersView, a collection of FilterChipView (the chips' fills are plain
//                  UIViews bg=#FFFFFF@0.10 r=16, as in the Library)
//
// The page used to get a black plate behind the status bar and the field row. A plate is a view of ours that is
// sized on Spotify's layout passes, so when the header grew or shrank in an animation (the keyboard, the chips
// coming and going) it stood at the old size and cut the move off. There is none now: the header's own paint is
// held clear by SGRRepaint.x (sgr_searchHeaderRoot, sgr_searchFieldFill), which Spotify puts back on its passes,
// and the page behind it is black already.
//
// Spotify lays the field out and rebuilds its fill on passes that never reach the controller (the recents under it coming and
// going, the keyboard, a focus change), so the field is also dressed from the layout of its own container
// (MultilineSearchBarContainer), and the controller's passes are repeated a moment after the page appears. The glass
// carries a white film (SGRGlassFlatBox, prominent): the header has no backing, so the recents and the results scroll under
// the field, and plain glass over them read as no plate at all.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRSearchDock.h"
#import "Search.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Navbar/TabBarColor.h"

static char kContainerKey, kFiltersKey, kFieldGlassKey, kCancelGlassKey;

// Room the Cancel capsule takes beside its label at most, on each side.
static const CGFloat kCancelPadding = 12;

// The field's own fill: a plain UIView with the text view in it, one level under the container's wrapper. Known
// again once it is ours (its corners stay, its paint is gone).
static UIView *fieldFill(UIView *container) {
    if (!container) return nil;
    if (SGHidden(SGRKeyBottomSearch)) {
        UIView *named = SGFirstView(container, ^BOOL(UIView *view) {
            return [view.accessibilityIdentifier isEqualToString:@"SearchBarSearch.SearchField"] &&
                view.bounds.size.width >= 100 && view.bounds.size.height >= 20;
        });
        if (named) return named;
    }
    for (UIView *wrapper in container.subviews) {
        for (UIView *sub in wrapper.subviews) {
            if (![sub isMemberOfClass:UIView.class]) continue;
            if (sub.bounds.size.width < 100 || sub.bounds.size.height < 20) continue;
            if (sub == sgr_searchFieldFill || sub.layer.cornerRadius > 0) return sub;
        }
    }
    return nil;
}

// Cancel: the button beside the field, found by an identifier that says so, else as the one button in the container
// that is not the field and stands clear of it. It is wider than its label and the glass capsule is a little wider
// again, so it reaches past the button by what the gap to the field leaves it.
static UIView *cancelBeside(UIView *container, UIView *fill) {
    CGRect fieldFrame = [fill.superview convertRect:fill.frame toView:container];
    __block UIView *byName = nil, *byShape = nil;
    SGForEachView(container, ^(UIView *v) {
        if (v == container || v == fill || SGIsInside(v, fill) || v.bounds.size.width < 1) return;
        if ([v.accessibilityIdentifier containsString:@"Cancel"] && !byName) byName = v;
        if (byShape || !SGClassNamed(v.class, @"Button")) return;
        CGRect frame = [v.superview convertRect:v.frame toView:container];
        if (v.bounds.size.height >= 20 && v.bounds.size.width <= 140 && !CGRectIntersectsRect(frame, fieldFrame)) byShape = v;
    });
    return byName ?: byShape;
}

static void glassCancel(UIView *container, UIView *fill) {
    UIView *cancel = cancelBeside(container, fill);
    if (!cancel) return;
    CGRect fieldFrame = [fill.superview convertRect:fill.frame toView:container];
    CGRect frame = [cancel.superview convertRect:cancel.frame toView:container];
    CGFloat gap = MIN(fabs(CGRectGetMinX(frame) - CGRectGetMaxX(fieldFrame)), fabs(CGRectGetMinX(fieldFrame) - CGRectGetMaxX(frame)));
    CGFloat pad = MIN(kCancelPadding, MAX(0, floor(gap / 2) - 1));
    SGRUnclipUpTo(cancel, ^BOOL(UIView *v) { return v.superview == container.superview; });
    SGRGlassCapsuleInside(cancel, &kCancelGlassKey, CGSizeMake(cancel.bounds.size.width + 2 * pad, fill.bounds.size.height), YES);
    SGForEachView(cancel, ^(UIView *v) {
        if ([v isKindOfClass:UILabel.class] && ((UILabel *)v).textColor != UIColor.whiteColor) ((UILabel *)v).textColor = UIColor.whiteColor;
    });
}

// Spotify puts Cancel's text on the field's baseline, and its smaller font takes the capsule 1 or 2pt below the field's
// (9.1.90, 9.2.10). The two capsules share a middle here. A field of more lines keeps Cancel on its first.
//
// Cancel's capsule also ends past the page's margin: 9.2.10 pins the button 7 pt over the container's edge, and on 9.1.90
// the glass in the button is 8 pt wider than it. The capsule ends at the edge here, and the field gives up the width.
static void placeCancel(UIView *container) {
    static char kCancelKey, kEdgeKey;
    UIView *cancel = SGRFindByIdentifier(container, @"SearchBarSearch.CancelButton", &kCancelKey);
    if (!cancel) return;
    NSLayoutConstraint *edge = objc_getAssociatedObject(cancel, &kEdgeKey);
    if (!edge.active) {
        for (NSLayoutConstraint *c in cancel.superview.constraints) {
            if (c.firstItem == cancel && c.secondItem == cancel.superview && c.firstAttribute == NSLayoutAttributeTrailing) edge = c;
        }
        objc_setAssociatedObject(cancel, &kEdgeKey, edge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat over = 0;
    // From the glass's own constraint: the button can get its size after the container's last pass.
    for (NSLayoutConstraint *c in cancel.constraints) {
        if (c.secondItem == cancel && c.firstAttribute == NSLayoutAttributeTrailing) over = MIN(over, -c.constant);
    }
    if (edge && edge.constant != over) edge.constant = over;
    CGFloat off = CGRectGetMidY(container.bounds) - [cancel.superview convertPoint:cancel.center toView:container].y;
    CGAffineTransform moved = fabs(off) < 4 ? CGAffineTransformMakeTranslation(0, off) : CGAffineTransformIdentity;
    if (!CGAffineTransformEqualToTransform(cancel.transform, moved)) cancel.transform = moved;
}

// The field and Cancel of the header the container is in: glass capsules, Spotify's grey gone. Cheap to call on every pass.
static UIView *dressField(UIView *container) {
    if (!SGBelowiOS26() || !container || container.bounds.size.width < 1) return nil;
    UIView *fill = fieldFill(container);
    if (!fill) return nil;
    if (sgr_searchFieldFill != fill) sgr_searchFieldFill = fill;
    SGRGlassFlatBox(fill, &kFieldGlassKey, YES);
    glassCancel(container, fill);
    return fill;
}

// The native field and Cancel are hosted together, in the same window and
// controller. Their delegates, query pipeline and responder are never replaced.
// Keep the old header's layout slot (Spotify owns it), compensate its reserved
// space on the active list, and leave the filter row in the header.
static char kDockFieldKey, kDockCancelKey, kDockFieldDim, kDockCancelDim, kDockFieldFilm, kDockCancelFilm;
static const CGFloat kDockHeight = 48, kDockGap = 8, kDockMargin = 8;

@interface SGRLegacySearchDock : UIView
@property(nonatomic, weak) UIViewController *header;
@property(nonatomic, weak) UIView *page;
@property(nonatomic) BOOL ready;
@property(nonatomic, weak) UIView *originalParent;
@property(nonatomic, strong) UIView *nativeRow;
@property(nonatomic, strong) NSArray<NSLayoutConstraint *> *originalConstraints, *dockConstraints;
@property(nonatomic, strong) NSMapTable<UIVisualEffectView *, UIVisualEffect *> *nativeEffects;
@property(nonatomic, strong) NSLayoutConstraint *bottomConstraint, *parkedTopConstraint;
@property(nonatomic) CGRect originalFrame;
@property(nonatomic) NSUInteger originalIndex;
@property(nonatomic) BOOL originalTranslates;
@property(nonatomic) UIViewAutoresizing originalAutoresizing;
@property(nonatomic, strong) UIView *fieldBacking, *cancelBacking;
@property(nonatomic, strong) UIButton *closeButton, *clearButton;
@property(nonatomic, weak) UIControl *nativeClear;
@property(nonatomic, weak) UITextView *insetText;
@property(nonatomic, strong) NSMapTable<UITextView *, NSValue *> *nativeTextFrames, *appliedTextFrames;
@property(nonatomic) BOOL aligningText;
@property(nonatomic) BOOL textReconcilePending;
@property(nonatomic, weak) UITextView *insetOwner;
@property(nonatomic) UIEdgeInsets nativeInputInset, appliedInputInset;
@property(nonatomic) BOOL ownsInputInset;
@property(nonatomic) CGFloat requiredInputLeading;
@property(nonatomic) CGFloat normalFillLeading, normalFillWidth;
@property(nonatomic, strong) UIImageView *standaloneMagnifier;
@property(nonatomic) BOOL softwareKeyboardSeen, closeRequested;
@property(nonatomic) BOOL keyboardParked;
@property(nonatomic) CGRect parkedSlot;
@property(nonatomic) BOOL tabSuspended;
@property(nonatomic, weak) UIView *hiddenCancel;
@property(nonatomic) CGFloat hiddenCancelAlpha;
@property(nonatomic, weak) UIView *filterRow;
@property(nonatomic) CGAffineTransform filterTransform;
@property(nonatomic, weak) UIScrollView *list;
@property(nonatomic) UIEdgeInsets baseInset, appliedInset;
@property(nonatomic) BOOL hasInset, layingOut;
@property(nonatomic) CGFloat topRoom;
@property(nonatomic) BOOL floatingEntry;
@property(nonatomic) CGFloat entryDestination, originalAlpha;
@property(nonatomic) NSUInteger entryEpoch;
@property(nonatomic) CGRect fieldTarget, cancelTarget;
- (void)closeTapped;
@end

static SGRLegacySearchDock *sg_dock;
static char kDockFailedKey, kHeaderLeaving, kHeaderParkedKey, kHeaderParkedSlotKey;
static __weak UIWindow *sg_originWindow;
static __weak UIView *sg_originPill;
static __weak UIView *sg_originHost;
static NSUInteger sg_originIndex;
static BOOL sg_originPending;
static NSUInteger sg_originEpoch;
static CGRect sg_originFrame, sg_originSlot;
static NSTimeInterval sg_originTime;
static CGRect sg_keyboardScreenFrame;
static BOOL sg_keyboardFrameKnown;
static CFTimeInterval sg_keyboardBegan;
static NSTimeInterval sg_keyboardDuration;
static UIViewAnimationOptions sg_keyboardCurve;

// The header may appear before it has a window and before the dock is
// eligible to attach. Suppress only the source row of an explicit Browse
// -> Focused transition, never the controller or its filter chips.
static __weak UIView *sg_stagedRow;
static __weak UIView *sg_stageAttemptedRow;
static __weak UIViewController *sg_stagedHeader;
static float sg_stagedOpacity;
static NSUInteger sg_stageGeneration;
static BOOL sg_docking;

static void setRowOpacity(UIView *row, float opacity) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    row.layer.opacity = opacity;
    [CATransaction commit];
}

static void releaseStagedRow(UIViewController *header) {
    if (header && header != sg_stagedHeader) return;
    UIView *row = sg_stagedRow;
    sg_stagedRow = nil;
    sg_stagedHeader = nil;
    ++sg_stageGeneration;
    if (row && row.layer.opacity == 0) setRowOpacity(row, sg_stagedOpacity);
}

static void stageNativeRow(UIViewController *header, UIView *row) {
    if (!SGHidden(SGRKeyBottomSearch) || !row || row == sg_dock.nativeRow ||
        header.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact ||
        [objc_getAssociatedObject(header, &kHeaderLeaving) boolValue] ||
        [objc_getAssociatedObject(header, &kDockFailedKey) boolValue] ||
        !sg_originWindow || CACurrentMediaTime() - sg_originTime >= 2 ||
        (row.window && row.window != sg_originWindow) ||
        ![row isDescendantOfView:header.viewIfLoaded]) return;
    if (sg_stagedRow == row) {
        if (row.layer.opacity != 0) setRowOpacity(row, 0);
        return;
    }
    if (sg_stageAttemptedRow == row || row.hidden || row.layer.opacity <= 0.01) return;
    releaseStagedRow(nil);
    sg_stageAttemptedRow = row;
    sg_stagedRow = row;
    sg_stagedHeader = header;
    sg_stagedOpacity = row.layer.opacity;
    setRowOpacity(row, 0);
    NSUInteger generation = sg_stageGeneration;
    // Fail open if Spotify never supplies a usable native row. Do not
    // restart the timeout on each layout pass or leave the search unusable.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation == sg_stageGeneration) {
            releaseStagedRow(nil);
        }
    });
}

static UIViewController *headerForNativeRow(UIView *row) {
    static Class headerClass;
    if (!headerClass) headerClass = SGRSwiftClass(@"Search_FeatureImpl", @"HeaderViewController");
    for (UIResponder *responder = row.nextResponder; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        UIViewController *controller = (UIViewController *)responder;
        if ([controller isKindOfClass:headerClass] &&
            [row isDescendantOfView:controller.viewIfLoaded]) return controller;
    }
    return nil;
}

// A zero keyboard layout guide is valid with a hardware keyboard in the
// simulator. Never constrain to its top unconditionally. Use the safe area
// as the baseline and subtract only the visible keyboard overlap.
static CGFloat keyboardOverlap(UIWindow *window) {
    if (!window) return 0;
    CGRect keyboard = CGRectZero;
    if (sg_keyboardFrameKnown) {
        keyboard = [window convertRect:sg_keyboardScreenFrame fromCoordinateSpace:window.screen.coordinateSpace];
    } else if (@available(iOS 15.0, *)) {
        keyboard = window.keyboardLayoutGuide.layoutFrame;
    }
    return SGRSearchKeyboardOverlap(window, keyboard);
}

// The borrowed pill stays in window coordinates throughout the transition.
// A layout pass on the native header must never move its visible geometry.
static CGRect presentationFrameInWindow(UIView *view);
static void finishFloatingEntry(SGRLegacySearchDock *dock) {
    if (!dock.floatingEntry || sg_dock != dock) return;
    dock.floatingEntry = NO;
    ++dock.entryEpoch;
    [UIView performWithoutAnimation:^{
        [dock.fieldBacking.layer removeAllAnimations];
        [dock.cancelBacking.layer removeAllAnimations];
        [dock insertSubview:dock.fieldBacking atIndex:0];
        [dock addSubview:dock.cancelBacking];
        [dock addSubview:dock.closeButton];
        dock.cancelBacking.frame = dock.cancelTarget;
        dock.closeButton.frame = dock.cancelTarget;
        dock.fieldBacking.frame = dock.fieldTarget;
        [dock.fieldBacking layoutIfNeeded];
        SGRLegacySearchPillShowsPrompt(dock.fieldBacking, NO);
        dock.nativeRow.alpha = dock.originalAlpha;
        dock.cancelBacking.alpha = dock.closeButton.alpha = dock.clearButton.alpha = 1;
        [dock setNeedsLayout]; [dock layoutIfNeeded];
    }];
}

static void moveFloatingEntry(SGRLegacySearchDock *dock, CGFloat constant,
                              NSTimeInterval duration, UIViewAnimationOptions curve) {
    UIWindow *window = dock.window;
    if (sg_dock != dock || !dock.floatingEntry || !window || !dock.ready) return;
    if (dock.entryEpoch && fabs(dock.entryDestination - constant) < 0.1) return;
    dock.entryDestination = constant;
    UIView *pill = dock.fieldBacking;
    // Sample the presentation frame before changing any model geometry.
    CGRect from = presentationFrameInWindow(pill);
    UIView *close = dock.cancelBacking;
    // On the first tick the presentation layer may still describe its
    // former dock parent. Use the explicitly seeded window frame instead.
    CGRect closeFrom = dock.entryEpoch ? presentationFrameInWindow(close) : close.frame;
    CGFloat closeAlpha = dock.entryEpoch && close.layer.presentationLayer ? ((CALayer *)close.layer.presentationLayer).opacity : close.alpha;
    NSUInteger epoch = ++dock.entryEpoch;
    [UIView performWithoutAnimation:^{
        [pill.layer removeAllAnimations];
        [close.layer removeAllAnimations];
        close.frame = closeFrom;
        close.alpha = closeAlpha;
        pill.frame = from;
        [pill layoutIfNeeded];
        dock.bottomConstraint.constant = constant;
        [window setNeedsLayout]; [window layoutIfNeeded];
        [dock setNeedsLayout]; [dock layoutIfNeeded];
    }];
    CGRect safe = window.safeAreaLayoutGuide.layoutFrame;
    if (CGRectIsEmpty(safe)) safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
    CGRect to = CGRectOffset(dock.fieldTarget, CGRectGetMinX(safe)+kDockMargin,
        CGRectGetMaxY(safe)+constant-kDockHeight);
    CGRect closeTo = CGRectOffset(dock.cancelTarget, CGRectGetMinX(safe)+kDockMargin,
        CGRectGetMaxY(safe)+constant-kDockHeight);
    if (CGRectIsEmpty(to) || !CGRectIntersectsRect(to, window.bounds) || SGRReduceMotion() || duration <= 0) {
        finishFloatingEntry(dock);
        return;
    }
    [window bringSubviewToFront:pill];
    [window bringSubviewToFront:close];
    // One CGRect animation: both edges and Y share exactly the same progress.
    // When the right edges agree, its trajectory is strictly vertical.
    [UIView animateWithDuration:duration delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction animations:^{
        pill.frame = to;
        close.frame = closeTo;
        close.alpha = 1;
        [pill layoutIfNeeded];
    } completion:^(BOOL finished) {
        if (sg_dock == dock && dock.entryEpoch == epoch) finishFloatingEntry(dock);
    }];
}

// Prefer the actual tab-bar slot, including changes in safe area / bar
// layout while away from Search. Never reuse an unrelated tab's keyboard frame.
static CGRect parkedSlotForDock(SGRLegacySearchDock *dock) {
    return SGRSearchParkedSlot(dock.window, dock.parkedSlot);
}

// Park against the window's top, not its transient keyboard safe-area guide.
// A tab switch can rebuild the guide after the dock has already been laid out.
static BOOL applyDockVertical(SGRLegacySearchDock *dock, BOOL park, CGFloat focusedBottom) {
    if (!dock.window || !dock.parkedTopConstraint) return NO;
    if (park) {
        CGRect slot = parkedSlotForDock(dock);
        if (CGRectIsNull(slot)) return NO;
        CGFloat top = CGRectGetMinY(slot) - CGRectGetMinY(dock.window.bounds);
        BOOL changed = !dock.parkedTopConstraint.active || fabs(dock.parkedTopConstraint.constant-top) > 0.1;
        if (changed) {
            dock.parkedTopConstraint.constant = top;
            dock.bottomConstraint.active = NO;
            dock.parkedTopConstraint.active = YES;
        }
        return changed;
    }
    BOOL changed = !dock.bottomConstraint.active || fabs(dock.bottomConstraint.constant-focusedBottom) > 0.1;
    if (changed) {
        dock.parkedTopConstraint.active = NO;
        dock.bottomConstraint.constant = focusedBottom;
        dock.bottomConstraint.active = YES;
    }
    return changed;
}

static void undockSearch(UIViewController *header, BOOL animate);

void SGRLegacyMainSearchTabBarDidLayout(BOOL selected) {
    SGRLegacySearchDock *dock = sg_dock;
    if (!dock) return;
    UIViewController *header = dock.header;
    if (!header) { undockSearch(nil, NO); return; }
    if (!dock.ready || !dock.window || dock.closeRequested ||
        [objc_getAssociatedObject(header, &kHeaderLeaving) boolValue]) return;
    // Some tab switches keep the header controller attached. Its window
    // overlay must follow the actual selected tab even without disappearance.
    if (!selected) {
        if (dock.tabSuspended) return;
        dock.tabSuspended = YES;
        [UIView performWithoutAnimation:^{
            if (dock.floatingEntry) finishFloatingEntry(dock);
            dock.hidden = YES;
            dock.keyboardParked = YES;
            dock.softwareKeyboardSeen = YES;
            dock.closeButton.userInteractionEnabled = NO;
            dock.closeButton.accessibilityElementsHidden = YES;
            dock.cancelBacking.alpha = dock.closeButton.alpha = 0;
            [dock.insetText resignFirstResponder];
        }];
        objc_setAssociatedObject(header, &kHeaderParkedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    BOOL returning = dock.tabSuspended;
    if (returning) {
        dock.tabSuspended = NO;
        dock.keyboardParked = YES;
    }
    if (!dock.keyboardParked) return;
    CGRect slot = SGRSearchTabBarSlot(dock.window);
    if (!SGRSearchTabBarCanHost(header.viewIfLoaded)) {
        undockSearch(header, NO);
        return;
    }
    BOOL changed = !CGRectIsNull(slot) && !CGRectEqualToRect(slot, dock.parkedSlot);
    if (!CGRectIsNull(slot)) dock.parkedSlot = slot;
    changed = applyDockVertical(dock, YES, 0) || changed;
    if (returning || changed) {
        [dock.window setNeedsLayout];
        [dock setNeedsLayout];
    }
    if (returning) {
        // Tab-bar layout owns this call. Do not recursively lay out the
        // window while it is composing the search slot.
        __weak SGRLegacySearchDock *weakDock = dock;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRLegacySearchDock *current = weakDock;
            if (!current || sg_dock != current || current.tabSuspended || !current.window) return;
            [UIView performWithoutAnimation:^{
                [current.window layoutIfNeeded];
                [current layoutIfNeeded];
                current.closeButton.userInteractionEnabled = YES;
                current.closeButton.accessibilityElementsHidden = NO;
                current.cancelBacking.alpha = current.closeButton.alpha = 1;
                current.hidden = NO;
            }];
        });
    }
}

static void keyboardChanged(NSNotification *note) {
    if (!SGHidden(SGRKeyBottomSearch) && !sg_dock) return;
    NSValue *endFrame = note.userInfo[UIKeyboardFrameEndUserInfoKey];
    if ([note.name isEqualToString:UIKeyboardWillHideNotification]) {
        sg_keyboardFrameKnown = YES;
        sg_keyboardScreenFrame = CGRectZero;
    } else if (endFrame) {
        sg_keyboardFrameKnown = YES;
        sg_keyboardScreenFrame = endFrame.CGRectValue;
    }
    sg_keyboardBegan = CACurrentMediaTime();
    sg_keyboardDuration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    sg_keyboardCurve = (UIViewAnimationOptions)([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16);
    SGRLegacySearchDock *dock = sg_dock;
    if (!dock) return;
    UIViewController *header = dock.header;
    if (!header) { undockSearch(nil, NO); return; }
    UIWindow *window = dock.window;
    if (!window || !dock.bottomConstraint || !dock.ready || dock.tabSuspended) return;
    CGFloat overlap = keyboardOverlap(window);
    if (overlap > 1) dock.softwareKeyboardSeen = YES;
    BOOL hiding = [note.name isEqualToString:UIKeyboardWillHideNotification];
    // Keyboard visibility is not the lifetime of the results controller.
    // Keep Spotify's query, results and relocated input alive when it hides.
    BOOL park = overlap <= 1 && (dock.softwareKeyboardSeen || dock.keyboardParked) && !dock.closeRequested &&
        ![objc_getAssociatedObject(dock.header, &kHeaderLeaving) boolValue];
    if (dock.closeRequested || [objc_getAssociatedObject(dock.header, &kHeaderLeaving) boolValue]) return;
    if (hiding && !dock.softwareKeyboardSeen && !dock.keyboardParked) return;
    CGFloat constant = -kDockGap - overlap;
    if (park) {
        objc_setAssociatedObject(header, &kHeaderParkedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (overlap > 1) {
        objc_setAssociatedObject(header, &kHeaderParkedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (dock.floatingEntry) {
        if (park) finishFloatingEntry(dock);
        else {
            if (overlap > 0 || dock.entryEpoch) moveFloatingEntry(dock, constant, MAX(0.01, sg_keyboardDuration), sg_keyboardCurve);
            return;
        }
    }
    if (dock.keyboardParked == park && (park ? dock.parkedTopConstraint.active :
        (dock.bottomConstraint.active && fabs(dock.bottomConstraint.constant-constant) < 0.1))) return;
    [window layoutIfNeeded];
    dock.closeButton.userInteractionEnabled = YES;
    dock.closeButton.accessibilityElementsHidden = NO;
    [UIView animateWithDuration:SGRReduceMotion() ? 0 : sg_keyboardDuration delay:0
        options:sg_keyboardCurve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        dock.keyboardParked = park;
        applyDockVertical(dock, park, constant);
        [dock setNeedsLayout]; [window layoutIfNeeded]; [dock layoutIfNeeded];
        dock.cancelBacking.alpha = dock.closeButton.alpha = 1;
    } completion:nil];
}


BOOL SGRLegacySearchInputActive(void) {
    UIViewController *header = sg_dock.header;
    return header && sg_dock.ready && sg_dock.window &&
        ![objc_getAssociatedObject(header, &kHeaderLeaving) boolValue];
}
BOOL SGRLegacySearchTransitionBlocksMinimize(void) {
    return SGRLocalSearchDockActive() || (!sg_dock.tabSuspended && (SGRLegacySearchInputActive() || sg_originPill != nil));
}

BOOL SGRLegacySearchTransitionOwnsPill(UIView *pill) {
    return pill && pill == sg_originPill;
}

static CGRect presentationFrameInWindow(UIView *view) {
    CALayer *layer = view.layer.presentationLayer;
    CALayer *window = view.window.layer.presentationLayer;
    if (layer && view.superview == view.window && !CGRectIsEmpty(layer.frame)) return layer.frame;
    if (layer && window) return [layer convertRect:layer.bounds toLayer:window];
    return [view convertRect:view.bounds toView:view.window];
}

static void restoreBrowsePill(BOOL animated) {
    UIView *pill = sg_originPill;
    UIView *host = sg_originHost;
    UIWindow *window = sg_originWindow;
    if (!pill) return;
    sg_originPending = NO;
    CGRect from = presentationFrameInWindow(pill);
    CGRect to = sg_originSlot;
    CGRect expanded = SGRSearchTabBarSlot(window);
    if (!CGRectIsNull(expanded) && CGRectGetWidth(expanded) > kDockHeight*2) to = expanded;
    NSUInteger index = sg_originIndex;
    NSUInteger epoch = ++sg_originEpoch;
    [UIView performWithoutAnimation:^{
        [pill.layer removeAllAnimations];
        if (window && pill.superview != window) [window addSubview:pill];
        pill.frame = from;
        [pill layoutIfNeeded];
    }];
    void (^restore)(void) = ^{
        if (sg_originPill != pill || sg_originEpoch != epoch) return;
        sg_originPill = nil;
        if (host) {
            [host insertSubview:pill atIndex:MIN(index, host.subviews.count)];
            pill.frame = [host convertRect:to fromView:window];
            pill.isAccessibilityElement = YES;
            pill.userInteractionEnabled = YES;
            SGRLegacySearchPillShowsPrompt(pill, YES);
            SGRLegacySearchPillShowsGlyph(pill, YES);
        } else {
            [pill removeFromSuperview];
        }
        SGRRefreshSearchPresentation();
    };
    if (!animated || !window || SGRReduceMotion()) {
        restore();
        return;
    }
    NSTimeInterval duration = CACurrentMediaTime()-sg_keyboardBegan < 0.4 && sg_keyboardDuration > 0 ? sg_keyboardDuration : 0.27;
    [UIView animateWithDuration:duration delay:0 options:sg_keyboardCurve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
            pill.frame = to;
            [pill layoutIfNeeded];
            SGRLegacySearchPillShowsPrompt(pill, YES);
        } completion:^(BOOL finished) { restore(); }];
}

void SGRLegacyBeginSearchInputTransition(UIView *source) {
    releaseStagedRow(nil);
    sg_stageAttemptedRow = nil;
    UIWindow *window = source.window;
    UIView *host = source.superview;
    if (!window || !host || sg_originPill) return;
    ++sg_originEpoch;
    sg_originWindow = window;
    sg_originPill = source;
    sg_originPending = YES;
    sg_originHost = host;
    sg_originIndex = [host.subviews indexOfObjectIdenticalTo:source];
    // The touch can land while Browse is still expanding. Keep its rendered
    // pose for the lift, and cache the actual slot for the keyboard's return.
    sg_originSlot = SGRSearchTabBarSlot(window);
    if (CGRectIsNull(sg_originSlot)) sg_originSlot = [source convertRect:source.bounds toView:window];
    sg_originFrame = presentationFrameInWindow(source);
    if (CGRectIsEmpty(sg_originFrame) || CGRectGetMidY(sg_originFrame) < CGRectGetMidY(window.bounds))
        sg_originFrame = [source convertRect:source.bounds toView:window];
    sg_originTime = CACurrentMediaTime();
    [UIView performWithoutAnimation:^{
        [source.layer removeAllAnimations];
        [window addSubview:source];
        source.frame = sg_originFrame;
        source.userInteractionEnabled = NO;
        source.isAccessibilityElement = NO;
        [source layoutIfNeeded];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.85 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (sg_originPending && sg_originPill == source) restoreBrowsePill(NO);
    });
}

static void dockMaterial(UIView *backing, const void *glassKey, const void *dimKey, const void *filmKey) {
    UIView *glass = SGGlassFor(backing, glassKey);
    SGRTintBarGlass(glass);
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = backing.bounds;
    SGShapeGlass(glass, kDockHeight / 2, YES);
    glass.layer.cornerCurve = kCACornerCurveCircular;
    if (!SGBelowiOS26()) return;
    SGRDarkenGlass(glass, dimKey, kDockHeight / 2, SGUseLegacyGlass() ? 0.63 : SGRBarDim);
    UIView *film = SGRGlassFilm(backing, filmKey, glass, kDockHeight / 2);
    film.layer.cornerCurve = kCACornerCurveCircular;
    film.backgroundColor = SGUseLegacyGlass() ? [UIColor colorWithWhite:1 alpha:0.05] : SGRGlassFilmColor();
}

static UIView *namedIn(UIView *root, NSString *identifier) {
    if (!root) return nil;
    if ([root.accessibilityIdentifier isEqualToString:identifier]) return root;
    for (UIView *child in root.subviews) {
        UIView *found = namedIn(child, identifier);
        if (found) return found;
    }
    return nil;
}

// Keep the native input object and its delegate. Reserve a physical leading
// slot; an owned text-container inset is only the fallback when the native
// layout writes back an unshifted frame.
static BOOL isSearchTextPart(UIView *view) {
    NSString *identifier = view.accessibilityIdentifier;
    return [identifier isEqualToString:@"SearchBarSearch.TextField"] ||
        [identifier isEqualToString:@"SearchBarSearch.Placeholder"] ||
        [identifier isEqualToString:@"SearchBarSearch.Suffix"];
}

static void restoreInputInset(SGRLegacySearchDock *dock) {
    UITextView *text = dock.insetOwner;
    if (text && dock.ownsInputInset && UIEdgeInsetsEqualToEdgeInsets(text.textContainerInset, dock.appliedInputInset))
        text.textContainerInset = dock.nativeInputInset;
    dock.insetOwner = nil;
    dock.ownsInputInset = NO;
    dock.requiredInputLeading = 0;
}

static void restoreSearchTextFrame(SGRLegacySearchDock *dock) {
    dock.aligningText = YES;
    restoreInputInset(dock);
    for (UITextView *text in dock.appliedTextFrames.keyEnumerator) {
        NSValue *original = [dock.nativeTextFrames objectForKey:text];
        NSValue *applied = [dock.appliedTextFrames objectForKey:text];
        if (original && applied && CGRectEqualToRect(text.frame, applied.CGRectValue)) text.frame = original.CGRectValue;
    }
    [dock.nativeTextFrames removeAllObjects];
    [dock.appliedTextFrames removeAllObjects];
    dock.insetText = nil;
    dock.aligningText = NO;
}
// Spotify mirrors the row right to left: Cancel at the left, the magnifier and the start of the text at the right.
static BOOL mirrored(SGRLegacySearchDock *dock) {
    return dock.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

// How far in from the field's leading edge a view's own leading edge stands.
static CGFloat leadingIn(SGRLegacySearchDock *dock, UIView *view) {
    CGRect actual = [view.superview convertRect:view.frame toView:dock];
    return mirrored(dock) ? CGRectGetMaxX(dock.fieldTarget)-CGRectGetMaxX(actual) : CGRectGetMinX(actual)-CGRectGetMinX(dock.fieldTarget);
}

static CGFloat leadingInset(SGRLegacySearchDock *dock, UIEdgeInsets inset) {
    return mirrored(dock) ? inset.right : inset.left;
}

static UIEdgeInsets withLeadingInset(SGRLegacySearchDock *dock, UIEdgeInsets inset, CGFloat leading) {
    if (mirrored(dock)) inset.right = MAX(inset.right, leading);
    else inset.left = MAX(inset.left, leading);
    return inset;
}

// The frame cut to the field: `leading` in from its leading edge, 8 from the other.
static CGRect frameInField(SGRLegacySearchDock *dock, UIView *view, CGRect frame, CGFloat leading) {
    CGFloat left = CGRectGetMinX(dock.fieldTarget)+(mirrored(dock) ? 8 : leading);
    CGFloat right = CGRectGetMaxX(dock.fieldTarget)-(mirrored(dock) ? leading : 8);
    left = [dock convertPoint:CGPointMake(left, 0) toView:view.superview].x;
    right = [dock convertPoint:CGPointMake(right, 0) toView:view.superview].x;
    if (right-left < 1) return frame;
    CGFloat end = MIN(CGRectGetMaxX(frame), right);
    frame.origin.x = MAX(CGRectGetMinX(frame), left);
    frame.size.width = MAX(1, end-frame.origin.x);
    return frame;
}

static void alignSearchText(SGRLegacySearchDock *dock, UIView *fill) {
    if (!dock || !fill || dock.aligningText || CGRectGetWidth(dock.fieldTarget) < 80) return;
    if (!dock.nativeTextFrames) {
        dock.nativeTextFrames = [NSMapTable weakToStrongObjectsMapTable];
        dock.appliedTextFrames = [NSMapTable weakToStrongObjectsMapTable];
    }
    dock.aligningText = YES;
    // The real input is nested inside SearchField. The placeholder and
    // suffix are separate UITextViews attached directly to the native row.
    // All three share the same visual leading slot in dock coordinates.
    NSMutableArray<UITextView *> *live = [NSMutableArray new];
    CGFloat textStart = 42;
    // Lay out the placeholder first: its existing visual baseline is the
    // reference for the typed characters, including the native padding.
    for (NSString *identifier in @[@"SearchBarSearch.Placeholder", @"SearchBarSearch.TextField", @"SearchBarSearch.Suffix"]) {
        UIView *candidate = namedIn(dock.nativeRow, identifier);
        if (![candidate isKindOfClass:UITextView.class] || !candidate.superview) continue;
        UITextView *text = (UITextView *)candidate;
        [live addObject:text];
        BOOL input = [identifier isEqualToString:@"SearchBarSearch.TextField"];
        if (input) {
            dock.insetText = text;
            if (dock.insetOwner != text) {
                restoreInputInset(dock);
                dock.insetOwner = text;
                dock.nativeInputInset = text.textContainerInset;
            } else if (!dock.ownsInputInset || !UIEdgeInsetsEqualToEdgeInsets(text.textContainerInset, dock.appliedInputInset)) {
                dock.nativeInputInset = text.textContainerInset;
            }
        }
        NSValue *applied = [dock.appliedTextFrames objectForKey:text];
        NSValue *original = [dock.nativeTextFrames objectForKey:text];
        CGRect base = original && applied && CGRectEqualToRect(text.frame, applied.CGRectValue) ? original.CGRectValue : text.frame;
        [dock.nativeTextFrames setObject:[NSValue valueWithCGRect:base] forKey:text];
        UIEdgeInsets nativeInset = input ? dock.nativeInputInset : text.textContainerInset;
        CGFloat leading = MAX(36, textStart-leadingInset(dock, nativeInset)-text.textContainer.lineFragmentPadding);
        // Reserve actual view space for the editable input as well as the
        // placeholder. TextKit can invalidate its internal padding when
        // the bar changes width; a physical origin survives that relayout.
        // This runs outside native setters, and never lays out the text here.
        // Right to left the input keeps Spotify's frame and its inset alone makes the room: a center write keeps Spotify's
        // width, and with the start held in place the far end would then stand under the clear button, where a Latin
        // word begins.
        CGRect target = input && mirrored(dock) ? base : frameInField(dock, text, base, leading);
        [dock.appliedTextFrames setObject:[NSValue valueWithCGRect:target] forKey:text];
        if (!CGRectEqualToRect(text.frame, target)) text.frame = target;
        if ([identifier isEqualToString:@"SearchBarSearch.Placeholder"]) {
            CGFloat start = leadingIn(dock, text)+leadingInset(dock, text.textContainerInset)+text.textContainer.lineFragmentPadding;
            if (start >= 36 && start <= 52) textStart = start;
        }
        if (input) {
            // Some native layout paths restore the frame to x=8 after the
            // setters. Reserve the missing distance in the real text layout
            // as well, but never add it twice when the physical frame sticks.
            dock.requiredInputLeading = MAX(0, textStart-leadingIn(dock, text)-text.textContainer.lineFragmentPadding);
            UIEdgeInsets inset = withLeadingInset(dock, nativeInset, dock.requiredInputLeading);
            dock.appliedInputInset = inset;
            dock.ownsInputInset = YES;
            if (!UIEdgeInsetsEqualToEdgeInsets(text.textContainerInset, inset)) text.textContainerInset = inset;
        }
    }
    // If Spotify rebuilt an input while docked, restore the discarded view
    // before relinquishing ownership. Never carry its old frame to the new one.
    for (UITextView *old in dock.appliedTextFrames.keyEnumerator.allObjects) {
        if ([live containsObject:old]) continue;
        NSValue *original = [dock.nativeTextFrames objectForKey:old];
        NSValue *applied = [dock.appliedTextFrames objectForKey:old];
        if (original && applied && CGRectEqualToRect(old.frame, applied.CGRectValue)) old.frame = original.CGRectValue;
        [dock.appliedTextFrames removeObjectForKey:old];
        [dock.nativeTextFrames removeObjectForKey:old];
    }
    if (dock.insetText && ![live containsObject:dock.insetText]) { restoreInputInset(dock); dock.insetText = nil; }
    dock.aligningText = NO;
}

// Coalesce native changes until the native layout pass has returned. Never
// call layout or another hooked setter from inside a setter on UITextView.
static BOOL visibleIn(UIView *view, UIView *root);
static void scheduleSearchTextReconcile(SGRLegacySearchDock *dock) {
    if (!dock.ready || dock.aligningText || dock.layingOut || dock.textReconcilePending || dock.tabSuspended) return;
    dock.textReconcilePending = YES;
    __weak SGRLegacySearchDock *weakDock = dock;
    dispatch_async(dispatch_get_main_queue(), ^{
        SGRLegacySearchDock *current = weakDock;
        current.textReconcilePending = NO;
        if (!current || sg_dock != current || !current.ready || current.tabSuspended || current.hidden || !current.window) return;
        alignSearchText(current, fieldFill(current.nativeRow));
        UIControl *clear = (UIControl *)namedIn(current.nativeRow, @"SearchBarSearch.ClearButton");
        BOOL shouldShow = [clear isKindOfClass:UIControl.class] && clear.enabled && visibleIn(clear, fieldFill(current.nativeRow));
        if (current.nativeClear != clear || current.clearButton.hidden == shouldShow) [current setNeedsLayout];
    });
}

static void reconcileSearchTextPart(UIView *view) {
    SGRLegacySearchDock *dock = sg_dock;
    if (dock.ready && isSearchTextPart(view) && [view isDescendantOfView:dock.nativeRow]) scheduleSearchTextReconcile(dock);
}

// Restore only the insets we own. If Spotify replaced its inset while the
// dock was up, that new value becomes the baseline rather than accumulating.
static void restoreDockList(SGRLegacySearchDock *dock) {
    UIScrollView *list = dock.list;
    if (list && dock.hasInset && UIEdgeInsetsEqualToEdgeInsets(list.contentInset, dock.appliedInset)) {
        BOOL atTop = fabs(list.contentOffset.y + list.adjustedContentInset.top) < 2;
        list.contentInset = dock.baseInset;
        if (atTop) list.contentOffset = CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top);
    }
    dock.list = nil;
    dock.hasInset = NO;
}

static BOOL visibleIn(UIView *view, UIView *root) {
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return NO;
        if (v == root) return YES;
    }
    return NO;
}

static UIScrollView *searchListIn(UIView *root) {
    if (!root || root.hidden || root.alpha < 0.01 || [root isKindOfClass:SGRLegacySearchDock.class]) return nil;
    if ([root isKindOfClass:UICollectionView.class] && SGClassNamed(root.class, @"TouchCancellingCollectionView")) return (UIScrollView *)root;
    // Search switcher may briefly retain both lists during a transition.
    for (UIView *child in root.subviews.reverseObjectEnumerator) {
        UIScrollView *found = searchListIn(child);
        if (found) return found;
    }
    return nil;
}

static void adjustDockList(SGRLegacySearchDock *dock) {
    UIView *page = dock.page;
    if (!page || !dock.window) return;
    UIScrollView *list = searchListIn(page);
    BOOL listChanged = list != dock.list;
    if (listChanged) { restoreDockList(dock); dock.list = list; }
    if (!list) return;
    UIEdgeInsets current = list.contentInset;
    if (!dock.hasInset || !UIEdgeInsetsEqualToEdgeInsets(current, dock.appliedInset)) dock.baseInset = current;
    UIEdgeInsets target = dock.baseInset;
    target.top -= dock.topRoom;
    if (!SGBelowiOS26()) {
        // The system search list starts at the window's top. Removing the old
        // header must still leave the first result below the status bar.
        CGFloat viewportTop = [list convertPoint:list.bounds.origin toView:dock.window].y;
        CGFloat safeTop = CGRectGetMinY(dock.window.safeAreaLayoutGuide.layoutFrame);
        CGFloat automaticTop = list.adjustedContentInset.top - current.top;
        target.top = MAX(target.top, safeTop - viewportTop - automaticTop);
    }
    // The safe area may already include Spotify's tab bar or keyboard room.
    // Replace that reservation with the actual dock's top, never add it twice.
    CGRect row = [dock convertRect:dock.bounds toView:list];
    CGFloat bottomRoom = MAX(0, CGRectGetMaxY(list.bounds) - CGRectGetMinY(row) + kDockGap);
    CGFloat automaticBottom = list.adjustedContentInset.bottom - current.bottom;
    target.bottom = MAX(0, bottomRoom) - automaticBottom;
    dock.appliedInset = target;
    dock.hasInset = YES;
    if (!UIEdgeInsetsEqualToEdgeInsets(current, target)) {
        BOOL atTop = fabs(list.contentOffset.y + list.adjustedContentInset.top) < 2;
        list.contentInset = target;
        if (atTop) list.contentOffset = CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top);
    }
}


@implementation SGRLegacySearchDock
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && sg_dock == self) {
        __weak SGRLegacySearchDock *weakDock = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRLegacySearchDock *dock = weakDock;
            if (dock && sg_dock == dock && !dock.window) undockSearch(nil, NO);
        });
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    UIView *row = self.nativeRow;
    // After undockSearch has given Spotify its Cancel and glass back, a late
    // pass must not hide them again.
    if (!row || self.layingOut || sg_dock != self) return;
    if (row.superview != self) {
        __weak SGRLegacySearchDock *weakDock = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRLegacySearchDock *dock = weakDock;
            if (dock && sg_dock == dock && dock.nativeRow.superview != dock) undockSearch(dock.header, NO);
        });
        return;
    }
    self.layingOut = YES;
    BOOL rtl = mirrored(self);
    // Keep Spotify's text layout at its intrinsic 32pt height. The glass and
    // touch target occupy 48pt; the text and caret are not scaled.
    CGFloat rowHeight = CGRectGetHeight(self.originalFrame);
    if (rowHeight < 20 || rowHeight > 48) rowHeight = 32;
    CGRect frame = CGRectMake(0, (self.bounds.size.height-rowHeight)/2, self.bounds.size.width, rowHeight);
    CGRect parkedFrame = CGRectZero, parkedClose = CGRectZero;
    if (self.keyboardParked) {
        parkedFrame = [self convertRect:parkedSlotForDock(self) fromView:self.window];
        parkedFrame.origin.y = 0;
        parkedFrame.size.height = kDockHeight;
        // The tab bar supplies the entire trailing room. Split it into the
        // input and the persistent close button, just as above the keyboard.
        parkedClose = CGRectMake(rtl ? CGRectGetMinX(parkedFrame) : CGRectGetMaxX(parkedFrame)-kDockHeight, 0, kDockHeight, kDockHeight);
        if (rtl) parkedFrame.origin.x += kDockHeight+kDockGap;
        parkedFrame.size.width = MAX(1, CGRectGetWidth(parkedFrame)-kDockHeight-kDockGap);
        if (self.normalFillWidth > 80) {
            frame.origin.x = CGRectGetMinX(parkedFrame) - self.normalFillLeading;
            frame.size.width = MAX(100, CGRectGetWidth(parkedFrame) + self.bounds.size.width - self.normalFillWidth);
        }
    }
    if (!CGRectEqualToRect(row.frame, frame)) { row.frame = frame; [row setNeedsLayout]; }
    [row layoutIfNeeded];
    UIView *fill = fieldFill(row);
    UIView *cancel = namedIn(row, @"SearchBarSearch.CancelButton");
    if (!fill || !cancel) {
        self.layingOut = NO;
        if (self.ready) {
            __weak SGRLegacySearchDock *weakDock = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                SGRLegacySearchDock *dock = weakDock;
                if (dock && sg_dock == dock && (!fieldFill(dock.nativeRow) || !namedIn(dock.nativeRow, @"SearchBarSearch.CancelButton"))) {
                    UIViewController *header = dock.header;
                    if (header) objc_setAssociatedObject(header, &kDockFailedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    undockSearch(header, NO);
                    [header.viewIfLoaded setNeedsLayout];
                }
            });
        }
        return;
    }
    sgr_searchFieldFill = fill;
    fill.backgroundColor = UIColor.clearColor;
    // From iOS 26 the field has glass of Spotify's: 9.2.10 makes it a glass
    // view inside a glass container, 9.1.90 puts a pane in it.
    // Keep the views and use the traveling capsule for the material.
    if (!SGBelowiOS26()) {
        NSMutableArray<UIView *> *parts = [fill.subviews mutableCopy];
        for (UIView *part = fill; part && part != row; part = part.superview) [parts addObject:part];
        for (UIView *part in parts) {
            if (![part isKindOfClass:UIVisualEffectView.class]) continue;
            UIVisualEffectView *pane = (UIVisualEffectView *)part;
            if (!pane.effect) continue;
            if (!self.nativeEffects) self.nativeEffects = [NSMapTable weakToStrongObjectsMapTable];
            [self.nativeEffects setObject:pane.effect forKey:pane];
            pane.effect = nil;
        }
    }
    UIView *oldField = objc_getAssociatedObject(fill, &kFieldGlassKey);
    UIView *oldCancel = objc_getAssociatedObject(cancel, &kCancelGlassKey);
    oldField.hidden = YES;
    oldCancel.hidden = YES;
    CGRect f = [fill convertRect:fill.bounds toView:self];
    CGRect c = [cancel convertRect:cancel.bounds toView:self];
    CGFloat midX = MIN(CGRectGetWidth(self.bounds)-kDockHeight/2, MAX(kDockHeight/2, CGRectGetMidX(c)));
    if (!self.keyboardParked) {
        self.normalFillLeading = CGRectGetMinX(f) - CGRectGetMinX(row.frame);
        self.normalFillWidth = CGRectGetWidth(f);
    }
    CGFloat left = CGRectGetMinX(f), right = CGRectGetMaxX(f);
    if (rtl) left = MAX(left, midX+kDockHeight/2+kDockGap);
    else right = MIN(right, midX-kDockHeight/2-kDockGap);
    self.fieldTarget = self.keyboardParked ? parkedFrame : CGRectMake(left, 0, MAX(1, right-left), kDockHeight);
    if (!self.floatingEntry) self.fieldBacking.frame = self.fieldTarget;
    // The borrowed capsule owns only the moving glass after entry. Its
    // old glyph is replaced by a sibling of the native input, not a child
    // of the field's fill or the text layout canvas.
    if (!self.floatingEntry) {
        if (!self.standaloneMagnifier) {
            self.standaloneMagnifier = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
            self.standaloneMagnifier.tintColor = UIColor.whiteColor;
            self.standaloneMagnifier.contentMode = UIViewContentModeScaleAspectFit;
            self.standaloneMagnifier.userInteractionEnabled = NO;
            [self addSubview:self.standaloneMagnifier];
        }
        SGRLegacySearchPillShowsGlyph(self.fieldBacking, NO);
        self.standaloneMagnifier.frame = CGRectMake(rtl ? CGRectGetMaxX(self.fieldTarget)-34 : CGRectGetMinX(self.fieldTarget)+14, (kDockHeight-20)/2, 20, 20);
    }
    alignSearchText(self, fill);
    self.cancelTarget = self.keyboardParked ? parkedClose : CGRectMake(midX-kDockHeight/2, 0, kDockHeight, kDockHeight);
    if (!self.floatingEntry || self.cancelBacking.superview == self) self.cancelBacking.frame = self.cancelTarget;
    if (!SGRLegacySearchTransitionOwnsPill(self.fieldBacking))
        dockMaterial(self.fieldBacking, &kDockFieldKey, &kDockFieldDim, &kDockFieldFilm);
    dockMaterial(self.cancelBacking, &kDockCancelKey, &kDockCancelDim, &kDockCancelFilm);
    // Leave the actual Cancel control and its target/action alive. The X
    // replaces all it draws: its label, and from iOS 26 a glass capsule
    // wider than the X. Through alpha: glass that was under a layer at
    // opacity 0 is not drawn again when the layer's opacity comes back.
    if (self.hiddenCancel != cancel) {
        self.hiddenCancel.alpha = self.hiddenCancelAlpha;
        self.hiddenCancel = cancel;
        self.hiddenCancelAlpha = cancel.alpha;
    }
    if (cancel.alpha != 0) [UIView performWithoutAnimation:^{ cancel.alpha = 0; }];
    UIControl *clear = (UIControl *)namedIn(row, @"SearchBarSearch.ClearButton");
    if (self.nativeClear != clear) {
        for (UIView *part in self.nativeClear.subviews) part.layer.opacity = 1;
        self.nativeClear.accessibilityElementsHidden = NO;
        self.nativeClear = [clear isKindOfClass:UIControl.class] ? clear : nil;
    }
    BOOL showClear = self.nativeClear && visibleIn(self.nativeClear, fill) && self.nativeClear.enabled;
    // Keep Spotify's visibility and action. Its artwork is suppressed at
    // the layer, leaving the native control eligible on subsequent passes.
    if (self.nativeClear) {
        self.nativeClear.accessibilityElementsHidden = YES;
        for (UIView *part in self.nativeClear.subviews) part.layer.opacity = 0;
    }
    self.clearButton.hidden = !showClear;
    self.clearButton.frame = CGRectMake(rtl ? CGRectGetMinX(self.fieldTarget) : CGRectGetMaxX(self.fieldTarget)-44, 0, 44, kDockHeight);
    self.clearButton.accessibilityLabel = clear.accessibilityLabel;
    self.closeButton.frame = self.closeButton.superview == self.cancelBacking ? self.cancelBacking.bounds : self.cancelTarget;
    self.closeButton.accessibilityLabel = cancel.accessibilityLabel ?: NSLocalizedString(@"Cancel", nil);
    NSMutableArray<UIView *> *front = [NSMutableArray array];
    if (!self.floatingEntry) [front addObject:self.standaloneMagnifier];
    if (self.clearButton.superview == self) [front addObject:self.clearButton];
    if (self.closeButton.superview == self) [front addObject:self.closeButton];
    SGKeepInFront(self, front);
    adjustDockList(self);
    self.layingOut = NO;
}
// A real 48pt target sends the original Cancel action. Returning the
// smaller native button from hitTest used to allow touches outside its
// own bounds, which UIControl can then reject on touch-up.
- (void)clearTapped {
    SGRSendSearchAction(self.nativeClear);
    [self setNeedsLayout];
}
- (void)closeTapped {
    if (self.closeRequested) return;
    self.closeRequested = YES;
    // Cancel is a return to Browse, not a return to the last compact
    // circle. Expand before sending Spotify's native Cancel action.
    SGRSetTabBarMinimized(NO, YES);
    CGRect expanded = SGRSearchTabBarSlot(self.window);
    if (!CGRectIsNull(expanded) && CGRectGetWidth(expanded) > kDockHeight*2) sg_originSlot = expanded;
    UIViewController *header = self.header;
    if (!header) { undockSearch(nil, NO); return; }
    objc_setAssociatedObject(header, &kHeaderParkedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(header, &kHeaderParkedSlotKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *native = namedIn(self.nativeRow, @"SearchBarSearch.CancelButton");
    if ([native isKindOfClass:UIControl.class]) SGRSendSearchAction((UIControl *)native);
    // If the original action did not dismiss, make the native Cancel
    // available again instead of trapping the user behind the overlay.
    __weak SGRLegacySearchDock *weakDock = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRLegacySearchDock *dock = weakDock;
        if (!dock || sg_dock != dock) return;
        UIViewController *header = dock.header;
        if (header) objc_setAssociatedObject(header, &kDockFailedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        undockSearch(header, NO);
        [header.viewIfLoaded setNeedsLayout];
    });
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.ready || self.hidden || self.tabSuspended || self.floatingEntry || self.closeRequested) return NO;
    return CGRectContainsPoint(self.fieldTarget, point) || CGRectContainsPoint(self.cancelTarget, point);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.alpha < 0.01 || ![self pointInside:point withEvent:event]) return nil;
    if (CGRectContainsPoint(self.cancelTarget, point) && self.closeButton.userInteractionEnabled) return self.closeButton;
    if (!self.clearButton.hidden && self.clearButton.userInteractionEnabled && CGRectContainsPoint(self.clearButton.frame, point)) return self.clearButton;
    UIView *row = self.nativeRow;
    CGPoint p = [self convertPoint:point toView:row];
    p.y = MAX(1, MIN(row.bounds.size.height-1, p.y));
    UIView *hit = [row hitTest:p withEvent:event];
    UIView *text = namedIn(row, @"SearchBarSearch.TextField");
    if (hit && text && (hit == text || [hit isDescendantOfView:text])) return hit;
    return text.userInteractionEnabled && !text.hidden ? text : nil;
}
@end

static void undockSearch(UIViewController *header, BOOL animate) {
    SGRLegacySearchDock *dock = sg_dock;
    if (!dock || (header && dock.header != header)) return;
    UIViewController *owner = dock.header;
    SGRFilterHitTest(owner.viewIfLoaded, nil);
    BOOL leaving = owner && [objc_getAssociatedObject(owner, &kHeaderLeaving) boolValue];
    if (leaving && !dock.closeRequested && (dock.keyboardParked || dock.softwareKeyboardSeen)) {
        objc_setAssociatedObject(owner, &kHeaderParkedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect slot = parkedSlotForDock(dock);
        if (!CGRectIsNull(slot) && CGRectContainsRect(dock.window.bounds, slot))
            objc_setAssociatedObject(owner, &kHeaderParkedSlotKey, [NSValue valueWithCGRect:slot], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Switching tabs is not Cancel. Do not leave a window-level pill or a
    // pending reverse animation over the destination tab.
    if (leaving && !dock.closeRequested) animate = NO;
    sg_dock = nil;
    ++dock.entryEpoch;
    dock.floatingEntry = NO;
    // Reverse the same window-space motion as entry. Keep the actual close
    // glyph with its glass while the native row is restored to Spotify.
    UIView *close = dock.cancelBacking;
    UIWindow *window = dock.window;
    BOOL reverse = animate && window && sg_originPill && !SGRReduceMotion();
    if (reverse) {
        CGRect from = presentationFrameInWindow(close);
        [UIView performWithoutAnimation:^{
            [close.layer removeAllAnimations];
            [window addSubview:close]; close.frame = from;
            [close addSubview:dock.closeButton]; dock.closeButton.frame = close.bounds;
            dock.closeButton.userInteractionEnabled = NO;
        }];
        CGRect to = CGRectMake(CGRectGetMidX(window.bounds)-kDockHeight/2, CGRectGetMidY(sg_originSlot)-kDockHeight/2, kDockHeight, kDockHeight);
        NSTimeInterval duration = CACurrentMediaTime()-sg_keyboardBegan < 0.4 && sg_keyboardDuration > 0 ? sg_keyboardDuration : 0.27;
        [UIView animateWithDuration:duration delay:0 options:sg_keyboardCurve | UIViewAnimationOptionBeginFromCurrentState animations:^{
            close.frame = to; close.alpha = 0;
        } completion:^(__unused BOOL finished) { [close removeFromSuperview]; }];
    } else if (close.superview != dock) {
        [close.layer removeAllAnimations]; [close removeFromSuperview];
    }
    restoreSearchTextFrame(dock);
    for (UIVisualEffectView *pane in dock.nativeEffects.keyEnumerator) {
        if (!pane.effect) pane.effect = [dock.nativeEffects objectForKey:pane];
    }
    dock.hiddenCancel.alpha = dock.hiddenCancelAlpha;
    UIView *row = dock.nativeRow;
    row.alpha = dock.originalAlpha;
    if (SGRLegacySearchTransitionOwnsPill(dock.fieldBacking)) restoreBrowsePill(animate);
    restoreDockList(dock);
    dock.filterRow.transform = dock.filterTransform;
    dock.parkedTopConstraint.active = NO;
    [NSLayoutConstraint deactivateConstraints:dock.dockConstraints];
    UIView *parent = dock.originalParent;
    if (row.superview == dock && parent) {
        for (UIView *part in dock.nativeClear.subviews) part.layer.opacity = 1;
        dock.nativeClear.accessibilityElementsHidden = NO;
        if (leaving) {
            sg_stagedRow = row;
            sg_stagedHeader = dock.header;
            sg_stagedOpacity = row.layer.opacity;
            setRowOpacity(row, 0);
        }
        [parent insertSubview:row atIndex:MIN(dock.originalIndex, parent.subviews.count)];
        row.translatesAutoresizingMaskIntoConstraints = dock.originalTranslates;
        row.autoresizingMask = dock.originalAutoresizing;
        row.frame = dock.originalFrame;
        [NSLayoutConstraint activateConstraints:dock.originalConstraints];
        UIView *fill = fieldFill(row), *cancel = namedIn(row, @"SearchBarSearch.CancelButton");
        if (fill) ((UIView *)objc_getAssociatedObject(fill, &kFieldGlassKey)).hidden = NO;
        if (cancel) ((UIView *)objc_getAssociatedObject(cancel, &kCancelGlassKey)).hidden = NO;
        [parent setNeedsLayout];
    }
    [dock removeFromSuperview];
    SGRRefreshSearchPresentation();
}

static BOOL dockSearch(UIViewController *header, UIView *row) {
    if (!SGHidden(SGRKeyBottomSearch) || !header.viewIfLoaded.window || [objc_getAssociatedObject(header, &kDockFailedKey) boolValue]) return NO;
    UIView *root = header.viewIfLoaded;
    UIViewController *owner = header.parentViewController;
    while (owner && !SGClassNamed(owner.class, @"SearchUIContainerViewControllerImpl")) owner = owner.parentViewController;
    UIView *page = owner.viewIfLoaded;
    UIWindow *window = page.window;
    if (!window || window != root.window || !visibleIn(root, page)) return NO;
    if (!SGRSearchTabBarCanHost(root)) { undockSearch(header, NO); return NO; }
    // The full-width bottom treatment is for the phone layout, not iPad split columns.
    if (header.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact) { undockSearch(header, NO); return NO; }
    SGRLegacySearchDock *dock = sg_dock;
    if (dock && (dock.header != header || (row && row != dock.nativeRow))) { undockSearch(nil, NO); dock = nil; }
    if (!dock) {
        if (!row.superview || !fieldFill(row) || !namedIn(row, @"SearchBarSearch.TextField") || !namedIn(row, @"SearchBarSearch.CancelButton")) return NO;
        dock = [SGRLegacySearchDock new];
        dock.header = header;
        dock.page = page;
        BOOL resumeParked = [objc_getAssociatedObject(header, &kHeaderParkedKey) boolValue] && !sg_originPending;
        if (resumeParked) {
            dock.softwareKeyboardSeen = YES;
            NSValue *savedSlot = objc_getAssociatedObject(header, &kHeaderParkedSlotKey);
            if (savedSlot) dock.parkedSlot = savedSlot.CGRectValue;
        }
        dock.nativeRow = row;
        dock.originalAlpha = row.alpha;
        dock.originalParent = row.superview;
        dock.originalIndex = [row.superview.subviews indexOfObject:row];
        dock.originalFrame = row.frame;
        dock.originalTranslates = row.translatesAutoresizingMaskIntoConstraints;
        dock.originalAutoresizing = row.autoresizingMask;
        NSMutableArray<NSLayoutConstraint *> *constraints = [NSMutableArray new];
        for (UIView *v = row.superview; v; v = v.superview) {
            for (NSLayoutConstraint *c in v.constraints) {
                if (c.active && (c.firstItem == row || c.secondItem == row) && ![NSStringFromClass(c.class) containsString:@"AutoresizingMask"]) [constraints addObject:c];
            }
            if (v == root) break;
        }
        dock.originalConstraints = constraints;
        dock.topRoom = CGRectGetHeight(row.bounds) + 16; // measured header row plus 8pt padding on each side
        dock.translatesAutoresizingMaskIntoConstraints = NO;
        UIView *pill = sg_originPending && sg_originPill.superview == window ? sg_originPill : nil;
        if (pill) sg_originPending = NO;
        if (pill) dock.parkedSlot = sg_originSlot;
        dock.floatingEntry = pill != nil && !SGRReduceMotion();
        dock.fieldBacking = pill ?: [UIView new];
        dock.fieldBacking.userInteractionEnabled = NO;
        dock.cancelBacking = [UIView new]; dock.cancelBacking.userInteractionEnabled = NO;
        if (!dock.floatingEntry) [dock addSubview:dock.fieldBacking];
        [dock addSubview:dock.cancelBacking];
        dock.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [dock.closeButton setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
        dock.closeButton.tintColor = UIColor.whiteColor;
        [dock.closeButton addTarget:dock action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [dock addSubview:dock.closeButton];
        dock.clearButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [dock.clearButton setImage:[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
        dock.clearButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
        dock.clearButton.tintColor = [UIColor colorWithWhite:1 alpha:0.60];
        [dock.clearButton addTarget:dock action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
        [dock addSubview:dock.clearButton];
        // The Search page is below the tab stack and can clip the field.
        // Host in its own existing UIWindow, above the tab stack, not a new window.
        // Seed the frame even if we are inside the window's current layout
        // pass, so a deferred Auto Layout pass cannot leave a zero-size dock.
        CGRect safe = window.safeAreaLayoutGuide.layoutFrame;
        if (CGRectIsEmpty(safe)) safe = UIEdgeInsetsInsetRect(window.bounds, window.safeAreaInsets);
        CGFloat overlap = resumeParked ? 0 : keyboardOverlap(window);
        dock.softwareKeyboardSeen = resumeParked || overlap > 1;
        CGFloat bottomY = CGRectGetMaxY(safe) - overlap;
        dock.frame = CGRectMake(CGRectGetMinX(safe)+kDockMargin, bottomY-kDockGap-kDockHeight, MAX(0, CGRectGetWidth(safe)-2*kDockMargin), kDockHeight);
        [window addSubview:dock];
        dock.bottomConstraint = [dock.bottomAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.bottomAnchor constant:-kDockGap-overlap];
        dock.parkedTopConstraint = [dock.topAnchor constraintEqualToAnchor:window.topAnchor];
        dock.dockConstraints = @[[dock.leadingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.leadingAnchor constant:kDockMargin],
                                 [dock.trailingAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.trailingAnchor constant:-kDockMargin],
                                 [dock.heightAnchor constraintEqualToConstant:kDockHeight], dock.bottomConstraint];
        [NSLayoutConstraint activateConstraints:dock.dockConstraints];
        UIView *text = namedIn(row, @"SearchBarSearch.TextField");
        BOOL hadFocus = text.isFirstResponder;
        [NSLayoutConstraint deactivateConstraints:constraints];
        sg_dock = dock;
        [dock addSubview:row];
        // Keep the new row invisible until the actual Browse pill reaches it.
        // Validation below uses layout geometry rather than these staged alphas.
        // Reveal only after reparenting, in the same main-thread pass.
        // The visibility check below must see the real native opacity.
        releaseStagedRow(header);
        dock.originalAlpha = row.alpha;
        row.translatesAutoresizingMaskIntoConstraints = YES;
        row.autoresizingMask = UIViewAutoresizingNone;
        [window layoutIfNeeded];
        [dock setNeedsLayout]; [dock layoutIfNeeded];
        CGRect actual = [dock convertRect:dock.bounds toView:window];
        if (dock.window != window || CGRectGetWidth(actual) < 100 || CGRectGetHeight(actual) < 40 ||
            !CGRectIntersectsRect(actual, window.bounds) || CGRectGetWidth(dock.fieldTarget) < 80 ||
            CGRectGetWidth(dock.closeButton.bounds) < 40 || row.hidden || row.alpha < 0.01 || row.superview != dock) {
            // Fail open: keep the original usable field and Cancel on this visit.
            objc_setAssociatedObject(header, &kDockFailedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            undockSearch(header, NO);
            if (hadFocus && !text.isFirstResponder) [text becomeFirstResponder];
            return NO;
        }
        // The header still reserves its old slot. Its empty area passes through
        // to results while the native filter chips remain interactive.
        __weak SGRLegacySearchDock *weakHitDock = dock;
        if (!SGRFilterHitTest(root, ^UIView *(UIView *hit, CGPoint point) {
            UIView *filters = weakHitDock.filterRow;
            return filters && hit && (hit == filters || [hit isDescendantOfView:filters]) ? hit : nil;
        })) {
            objc_setAssociatedObject(header, &kDockFailedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            undockSearch(header, NO);
            if (hadFocus && !text.isFirstResponder) [text becomeFirstResponder];
            return NO;
        }
        // Measure the native row once in the normal configuration, then
        // seed Parked before the first rendered frame on a returning tab.
        if (resumeParked) {
            [UIView performWithoutAnimation:^{
                dock.keyboardParked = YES;
                applyDockVertical(dock, YES, 0);
                dock.closeButton.userInteractionEnabled = YES;
                dock.closeButton.accessibilityElementsHidden = NO;
                dock.cancelBacking.alpha = dock.closeButton.alpha = 1;
                if (text.isFirstResponder) [text resignFirstResponder];
                [dock setNeedsLayout]; [window layoutIfNeeded]; [dock layoutIfNeeded];
            }];
        }
        dock.ready = YES;
        if (!resumeParked && hadFocus && !text.isFirstResponder) {
            __weak UIView *weakText = text;
            dispatch_async(dispatch_get_main_queue(), ^{ if (sg_dock == dock && weakText.window == dock.window) [weakText becomeFirstResponder]; });
        }
        if (dock.floatingEntry) {
            [UIView performWithoutAnimation:^{
                row.alpha = dock.clearButton.alpha = 0;
                // The X starts at the bottom centre, and follows the same
                // window-coordinate animation as the borrowed pill.
                [window addSubview:dock.cancelBacking];
                dock.cancelBacking.frame = CGRectMake(CGRectGetMidX(window.bounds)-kDockHeight/2,
                    CGRectGetMidY(sg_originFrame)-kDockHeight/2, kDockHeight, kDockHeight);
                [dock.cancelBacking addSubview:dock.closeButton];
                dock.closeButton.frame = dock.cancelBacking.bounds;
                dock.closeButton.alpha = 1;
                dock.cancelBacking.alpha = 0;
                [window bringSubviewToFront:pill];
                [window bringSubviewToFront:dock.cancelBacking];
            }];
            if (keyboardOverlap(window) > 0) {
                NSTimeInterval remaining = sg_keyboardDuration - (CACurrentMediaTime() - sg_keyboardBegan);
                moveFloatingEntry(dock, -kDockGap-keyboardOverlap(window), remaining > 0.02 ? remaining : 0.25, sg_keyboardCurve);
            } else {
                __weak SGRLegacySearchDock *weakDock = dock;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    SGRLegacySearchDock *live = weakDock;
                    if (live && live.floatingEntry && live.entryEpoch == 0)
                        moveFloatingEntry(live, -kDockGap-keyboardOverlap(live.window), 0.25, UIViewAnimationOptionCurveEaseInOut);
                });
            }
        } else if (pill) { SGRLegacySearchPillShowsPrompt(pill, NO); SGRLegacySearchPillShowsGlyph(pill, NO); }
        SGRRefreshSearchPresentation();
    }
    // The filter wrapper is an arranged sibling of the old field row. Slide
    // it into the released top slot without reparenting or hiding the chips.
    UIView *filters = SGRFindByIdentifier(root, SGRSearchFiltersIdentifier, &kFiltersKey);
    UIView *wrapper = filters.superview;
    if (wrapper && wrapper != dock.filterRow) {
        dock.filterRow.transform = dock.filterTransform;
        dock.filterRow = wrapper;
        dock.filterTransform = wrapper.transform;
    }
    if (wrapper) {
        CGAffineTransform moved = CGAffineTransformTranslate(dock.filterTransform, 0, -MAX(0, dock.topRoom-8));
        if (!CGAffineTransformEqualToTransform(wrapper.transform, moved)) wrapper.transform = moved;
    }
    if (dock.tabSuspended) return YES;
    if (dock.floatingEntry && dock.fieldBacking.superview == window) {
        if (dock.cancelBacking.superview == window) {
            if (window.subviews.lastObject != dock.cancelBacking) {
                [window bringSubviewToFront:dock.fieldBacking];
                [window bringSubviewToFront:dock.cancelBacking];
            }
        } else if (window.subviews.lastObject != dock.fieldBacking) [window bringSubviewToFront:dock.fieldBacking];
    } else if (window.subviews.lastObject != dock) [window bringSubviewToFront:dock];
    [dock setNeedsLayout];
    return YES;
}

static BOOL tryDockSearch(UIViewController *header, UIView *row) {
    if (sg_docking || [objc_getAssociatedObject(header, &kHeaderLeaving) boolValue]) return NO;
    sg_docking = YES;
    BOOL docked = dockSearch(header, row);
    sg_docking = NO;
    if ([objc_getAssociatedObject(header, &kDockFailedKey) boolValue]) releaseStagedRow(header);
    return docked;
}

static void stageHeaderRow(UIViewController *header) {
    UIView *root = header.viewIfLoaded;
    if (!SGHidden(SGRKeyBottomSearch) || !root || sg_docking) return;
    stageNativeRow(header, SGRFindByIdentifier(root, @"SearchBarSearch", &kContainerKey));
}

static void dress(UIViewController *controller) {
    BOOL legacy = SGBelowiOS26();
    if (sg_docking || (!legacy && !SGHidden(SGRKeyBottomSearch))) return;
    UIView *root = controller.viewIfLoaded;
    if (!root || root.bounds.size.width < 1) return;
    if (legacy) {
        if (sgr_searchHeaderRoot != root) sgr_searchHeaderRoot = root;
        if (root.layer.backgroundColor) root.layer.backgroundColor = NULL;
    }

    UIView *container = SGRFindByIdentifier(root, @"SearchBarSearch", &kContainerKey);
    stageNativeRow(controller, container);
    if (tryDockSearch(controller, container)) return;
    UIView *fill = dressField(container);

    static BOOL logged;
    if (!logged && root.window && fill) {
        logged = YES;
        SGLog(@"redesign search: results header %@, field %@, chips %@", NSStringFromCGRect(root.frame),
              NSStringFromCGRect(fill.frame), SGRFindByIdentifier(root, SGRSearchFiltersIdentifier, &kFiltersKey) ? @"found" : @"not shown");
    }
}

static void dressDefaultHeader(UIView *root) {
    if (!root || root.bounds.size.width < 1) return;
    if (sgr_searchHeaderRoot != root) sgr_searchHeaderRoot = root;
    if (root.layer.backgroundColor) root.layer.backgroundColor = NULL;

    UIView *container = SGRFindByIdentifier(root, @"SearchBarSearch", &kContainerKey);
    UIView *fill = dressField(container);

    static BOOL logged;
    if (!logged && root.window && fill) {
        logged = YES;
        SGLog(@"redesign search: results header %@, field %@, chips %@", NSStringFromCGRect(root.frame),
              NSStringFromCGRect(fill.frame), SGRFindByIdentifier(root, SGRSearchFiltersIdentifier, &kFiltersKey) ? @"found" : @"not shown");
    }
}

// Whether the container is the search page's own: the same class holds the field wherever Spotify's search results header is used.
static BOOL inSearchPage(UIView *container) {
    for (UIResponder *r = container.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) return SGClassNamed(r.class, @"Search_FeatureImpl");
    }
    return NO;
}

// Explicit appearance lifecycle avoids a delayed layout pass re-hosting a
// departing header after Cancel. Results reuse the same header instance.
%group SGRSearchHeaderLifecycle
%hook _TtC18Search_FeatureImpl20HeaderViewController
- (void)viewWillAppear:(BOOL)animated {
    objc_setAssociatedObject(self, &kHeaderLeaving, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kDockFailedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    releaseStagedRow((UIViewController *)self);
    stageHeaderRow((UIViewController *)self);
    %orig;
    dress((UIViewController *)self);
}
- (void)viewWillLayoutSubviews {
    stageHeaderRow((UIViewController *)self);
    %orig;
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    dress((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (![objc_getAssociatedObject(self, &kHeaderLeaving) boolValue]) dress((UIViewController *)self);
}
- (void)viewWillDisappear:(BOOL)animated {
    objc_setAssociatedObject(self, &kHeaderLeaving, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    releaseStagedRow((UIViewController *)self);
    undockSearch((UIViewController *)self, animated);
    %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    releaseStagedRow((UIViewController *)self);
    undockSearch((UIViewController *)self, NO);
}
%end
%end

// Enforce the physical leading slot at the native Swift input's write
// boundary, not by running another dock layout from inside a setter. The
// container can write frame or center after its own layout pass; a late
// write must not move the caret back under the separate magnifier.
static BOOL sg_searchInputGeometryWrite;
static SGRLegacySearchDock *inputSlotOwner(UITextView *text) {
    SGRLegacySearchDock *dock = sg_dock;
    if (!NSThread.isMainThread || !dock.ready || dock.aligningText || dock.tabSuspended ||
        dock.hidden || dock.closeRequested || sg_searchInputGeometryWrite ||
        ![text.accessibilityIdentifier isEqualToString:@"SearchBarSearch.TextField"] ||
        !text.superview || ![text isDescendantOfView:dock.nativeRow] ||
        CGRectGetWidth(dock.fieldTarget) < 80 || !CGAffineTransformIsIdentity(text.transform)) return nil;
    return dock;
}
static CGRect inputSlotFrame(SGRLegacySearchDock *dock, UITextView *text, CGRect proposed) {
    if (CGRectGetWidth(proposed) < 1) return proposed;
    return mirrored(dock) ? proposed : frameInField(dock, text, proposed, 36);
}
static void recordInputSlotWrite(SGRLegacySearchDock *dock, UITextView *text, CGRect proposed) {
    NSValue *last = [dock.appliedTextFrames objectForKey:text];
    // UIKit sometimes writes the current, already adjusted frame back.
    // Do not mistake that for a new native baseline.
    if (!last || !CGRectEqualToRect(last.CGRectValue, proposed))
        [dock.nativeTextFrames setObject:[NSValue valueWithCGRect:proposed] forKey:text];
    [dock.appliedTextFrames setObject:[NSValue valueWithCGRect:text.frame] forKey:text];
}

%group SGRLegacySearchNativeInputSlot
%hook _TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C08458TextView
- (void)setFrame:(CGRect)frame {
    UITextView *text = (UITextView *)self;
    SGRLegacySearchDock *dock = inputSlotOwner(text);
    if (!dock) { %orig; return; }
    CGRect adjusted = inputSlotFrame(dock, text, frame);
    sg_searchInputGeometryWrite = YES;
    %orig(adjusted);
    sg_searchInputGeometryWrite = NO;
    recordInputSlotWrite(dock, text, frame);
}
- (void)setCenter:(CGPoint)center {
    UITextView *text = (UITextView *)self;
    SGRLegacySearchDock *dock = inputSlotOwner(text);
    if (!dock) { %orig; return; }
    if (CGPointEqualToPoint(center, text.center)) { %orig; return; }
    CGRect proposed = text.frame;
    NSValue *last = [dock.appliedTextFrames objectForKey:text];
    NSValue *native = [dock.nativeTextFrames objectForKey:text];
    if (last && native && CGRectEqualToRect(last.CGRectValue, proposed))
        proposed.size = native.CGRectValue.size;
    proposed.origin = CGPointMake(center.x-CGRectGetWidth(proposed)/2, center.y-CGRectGetHeight(proposed)/2);
    CGRect adjusted = inputSlotFrame(dock, text, proposed);
    // A center write may not resize bounds. Preserve the original native
    // width in the baseline so repeated center writes never shrink it.
    center.x = CGRectGetMinX(adjusted)+CGRectGetWidth(text.frame)/2;
    sg_searchInputGeometryWrite = YES;
    %orig(center);
    sg_searchInputGeometryWrite = NO;
    recordInputSlotWrite(dock, text, proposed);
}
- (void)setTextContainerInset:(UIEdgeInsets)inset {
    UITextView *text = (UITextView *)self;
    SGRLegacySearchDock *dock = inputSlotOwner(text);
    if (dock && dock.insetOwner == text && dock.ownsInputInset) {
        if (!UIEdgeInsetsEqualToEdgeInsets(inset, dock.appliedInputInset)) dock.nativeInputInset = inset;
        CGFloat leading = MAX(0, 39-leadingIn(dock, text)-text.textContainer.lineFragmentPadding);
        inset = withLeadingInset(dock, inset, leading);
        dock.appliedInputInset = inset;
    }
    // Only the concrete class is hooked. No calls to layout or frame
    // setters, and no global UITextView hook or display link.
    %orig(inset);
}
- (void)layoutSubviews {
    %orig;
    UITextView *text = (UITextView *)self;
    SGRLegacySearchDock *dock = inputSlotOwner(text);
    if (!dock) return;
    CGFloat start = leadingIn(dock, text)+leadingInset(dock, text.textContainerInset)+text.textContainer.lineFragmentPadding;
    CGRect adjusted = inputSlotFrame(dock, text, text.frame);
    if (start < 36 || !CGRectEqualToRect(adjusted, text.frame))
        scheduleSearchTextReconcile(dock);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGHidden(SGRKeyBottomSearch)) {
        if (!SGBelowiOS26()) {
            SGRPassView(NSClassFromString(@"_TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C084527MultilineSearchBarContainer"), ^(UIView *v) { placeCancel(v); });
            return;
        }
        // Spotify builds the field's content again once the page is up; the passes after it dress what it built.
        SGRPassControllersNamed(@[@"_TtC18Search_FeatureImpl20HeaderViewController"], ^(UIViewController *c) { dressDefaultHeader(c.viewIfLoaded); });
        Class container = NSClassFromString(@"_TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C084527MultilineSearchBarContainer");
        if (!container) SGLog(@"class Search_ECMKit MultilineSearchBarContainer not found, the results header's field is dressed from the header's passes only");
        SGRPassView(container, ^(UIView *v) { if (v.window && inSearchPage(v)) dressField(v); });
        return;
    }
    for (NSNotificationName name in @[UIKeyboardWillChangeFrameNotification, UIKeyboardWillHideNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                   usingBlock:^(NSNotification *note) {
            if (NSThread.isMainThread) keyboardChanged(note);
            else dispatch_async(dispatch_get_main_queue(), ^{ keyboardChanged(note); });
        }];
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!SGHidden(SGRKeyBottomSearch) || ![note.object isKindOfClass:UITextView.class]) return;
        UITextView *text = note.object;
        if (NSThread.isMainThread) reconcileSearchTextPart(text);
        else dispatch_async(dispatch_get_main_queue(), ^{ reconcileSearchTextPart(text); });
    }];
    Class inputClass = NSClassFromString(@"_TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C08458TextView");
    if (inputClass) { %init(SGRLegacySearchNativeInputSlot, _TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C08458TextView = inputClass); }
    // Spotify builds the field's content again once the page is up; the passes after it dress what it built.
    Class header = SGRSwiftClass(@"Search_FeatureImpl", @"HeaderViewController");
    if (header) {
        %init(SGRSearchHeaderLifecycle, _TtC18Search_FeatureImpl20HeaderViewController = header);
    }
    Class container = NSClassFromString(@"_TtC13Search_ECMKitP33_4AAD529A9116A2BD7185A1FC1B0C084527MultilineSearchBarContainer");
    if (!container) SGLog(@"class Search_ECMKit MultilineSearchBarContainer not found, the results header's field is dressed from the header's passes only");
    SGRPassView(container, ^(UIView *v) {
        if (!SGBelowiOS26() && !SGHidden(SGRKeyBottomSearch) && !sg_dock) return;
        if (v == sg_dock.nativeRow) {
            SGRLegacySearchDock *dock = sg_dock;
            if (dock.ready && !dock.layingOut && !dock.aligningText && !dock.tabSuspended)
                alignSearchText(dock, fieldFill(v));
            scheduleSearchTextReconcile(dock);
        }
        else if (v.window && inSearchPage(v)) {
            UIViewController *header = headerForNativeRow(v);
            if (header && !sg_dock && !sg_docking &&
                [v.accessibilityIdentifier isEqualToString:@"SearchBarSearch"] &&
                ![objc_getAssociatedObject(header, &kHeaderLeaving) boolValue]) {
                stageNativeRow(header, v);
                if (tryDockSearch(header, v)) return;
            }
            if (!sg_docking) dressField(v);
        }
    });
    // The list switches independently of the header (recents, autocomplete,
    // submitted results). Reconcile insets on the owning controller's passes.
    SGRPassSwiftController(@"Search_FeatureImpl", @"SearchViewSwitcherViewController", ^(UIViewController *c) {
        if (sg_dock.window && [c.viewIfLoaded isDescendantOfView:sg_dock.page]) [sg_dock setNeedsLayout];
    });
}
