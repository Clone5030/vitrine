// The episode's comments presentation is not Navigation's sheet-view.
// Phone tree: PodcastInteractivity_BottomSheetKit.BottomSheetContainerView
// with CommentsHeader, CommentsViewV2 and CommentsFooter inside it.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"

static char kCloseGlassKey, kCommentsHeaderKey, kCommentsFooterKey, kCloseKey;
static const CGFloat kCommentsSheetDim = 0.48;
static char kComposerHolderKey, kComposerGlassKey;
static Class sg_commentsLoadingController;

// The loading pane has no header/footer yet. Its child controller is the
// exact CommentsLoadingViewController seen on the phone, not an arbitrary
// spinner inside the shared PodcastInteractivity sheet container.
static BOOL containsCommentsLoading(UIView *pane) {
    if (!sg_commentsLoadingController) return NO;
    __block BOOL found = NO;
    SGForEachView(pane, ^(UIView *view) {
        if (found) return;
        UIResponder *owner = view.nextResponder;
        if ([owner isKindOfClass:sg_commentsLoadingController] &&
            ((UIViewController *)owner).viewIfLoaded == view) found = YES;
    });
    return found;
}

// The actual editor is a UITextView (a scroll view). Put a noninteractive
// sibling behind it, not glass in the scrolling text canvas. The row owns
// the editor's size and keyboard layout; nothing intercepts typing or taps.
static void dressCommentsComposer(UIView *row) {
    if (![row.accessibilityIdentifier isEqualToString:@"Components.UI.CommentsFooter"]) return;
    UIView *holder = objc_getAssociatedObject(row, &kComposerHolderKey);
    UIView *field = SGRFindByIdentifier(row, @"comment-textfield-footer", NULL);
    if (!row.window || ![field isKindOfClass:UITextView.class] || field.superview != row ||
        field.hidden || field.alpha < 0.01 || field.bounds.size.width < 1 || field.bounds.size.height < 1) {
        holder.alpha = 0;
        return;
    }
    if (!holder) {
        holder = [UIView new];
        holder.userInteractionEnabled = NO;
        holder.accessibilityElementsHidden = YES;
        objc_setAssociatedObject(row, &kComposerHolderKey, holder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSUInteger fieldIndex = [row.subviews indexOfObjectIdenticalTo:field];
    NSUInteger holderIndex = [row.subviews indexOfObjectIdenticalTo:holder];
    if (holder.superview != row || holderIndex + 1 != fieldIndex)
        [row insertSubview:holder belowSubview:field];
    if (!CGRectEqualToRect(holder.frame, field.frame)) holder.frame = field.frame;
    holder.alpha = field.alpha;
    SGRGlassFillBox(holder, &kComposerGlassKey, YES);
    SGRHoldClear(field);
    if (field.layer.backgroundColor) field.backgroundColor = UIColor.clearColor;
    field.opaque = NO;
    field.layer.opaque = NO;
}

static void dressCommentsSheet(UIView *pane) {
    if (pane.bounds.size.width < 1 || pane.bounds.size.height < 1) return;
    UIView *header = SGRFindByIdentifier(pane, @"Components.UI.CommentsHeader", &kCommentsHeaderKey);
    UIView *footer = SGRFindByIdentifier(pane, @"Components.UI.CommentsFooter", &kCommentsFooterKey);
    BOOL loaded = header && footer;
    BOOL loading = !loaded && containsCommentsLoading(pane);
    if ((!loaded && !loading) || (loaded && !pane.window)) return;
    // Same material, geometry and chrome-stripping implementation as Queue;
    // leave the native presentation, grabber, list, keyboard and detents alone.
    UIView *glass = SGRGlassSheetView(pane);
    if (!glass) return;
    // Additional neutral black film stays below the rim and the content.
    // Do not change the separate presentation dimming behind the sheet.
    SGRDimSheetGlass(glass, kCommentsSheetDim);
    if (!loaded) return;
    dressCommentsComposer(footer);
    UIView *close = SGRFindByIdentifier(header, @"comment-sheet-close-button", &kCloseKey);
    if (close.bounds.size.width >= 44 && close.bounds.size.height >= 44) SGRGlassInside(close, &kCloseGlassKey, 44);
}

static char kQuickReactionGlass;

// ModalReactionPickerViewController owns the scrim and the anchored popup.
// Its ReactionRowContainer owns a single rounded fill around the scroll row.
// Keep the scrim, scroll view, gradient fades and native reaction controls.
static void dressQuickReactionRow(UIView *row) {
    if (!row.window || row.bounds.size.width < 1 || row.bounds.size.height < 1) return;
    for (UIView *fill in row.subviews) {
        if (![fill isMemberOfClass:UIView.class] || fill.layer.cornerRadius <= 0 ||
            !CGSizeEqualToSize(fill.bounds.size, row.bounds.size)) continue;
        BOOL hasScroll = NO;
        for (UIView *child in fill.subviews) if ([child isKindOfClass:UIScrollView.class]) { hasScroll = YES; break; }
        if (!hasScroll) continue;
        SGRHoldClear(fill);
        if (fill.layer.backgroundColor) fill.backgroundColor = UIColor.clearColor;
        fill.opaque = NO;
        fill.layer.opaque = NO;
        UIView *glass = SGGlassFor(fill, &kQuickReactionGlass);
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.accessibilityElementsHidden = YES;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        if (!CGRectEqualToRect(glass.frame, fill.bounds)) glass.frame = fill.bounds;
        SGShapeGlass(glass, MIN(fill.bounds.size.width, fill.bounds.size.height) / 2, YES);
        break;
    }
}

static char kReactionSegmentsCleared;

// The reaction sheet already draws its own underline below the segmented
// control. UIKit's rounded background and divider images are redundant.
// Keep the control, titles, selected index, targets and underline intact.
static void clearReactionSegments(UIView *header) {
    if (!header.window) return;
    for (UIView *child in header.subviews) {
        if (![child isKindOfClass:UIScrollView.class]) continue;
        for (UIView *view in child.subviews) {
            if (![view isKindOfClass:UISegmentedControl.class]) continue;
            UISegmentedControl *segments = (UISegmentedControl *)view;
            if (!objc_getAssociatedObject(segments, &kReactionSegmentsCleared)) {
                // A real transparent image also removes UIKit's own rendered
                // per-segment background and dividers, not just the UIView fill.
                static UIImage *clear;
                static dispatch_once_t once;
                dispatch_once(&once, ^{
                    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1)];
                    clear = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {}];
                });
                UIControlState states[] = { UIControlStateNormal, UIControlStateSelected,
                    UIControlStateHighlighted, UIControlStateDisabled,
                    UIControlStateSelected | UIControlStateHighlighted,
                    UIControlStateSelected | UIControlStateDisabled };
                NSUInteger count = sizeof(states) / sizeof(states[0]);
                for (NSUInteger i = 0; i < count; i++) {
                    [segments setBackgroundImage:clear forState:states[i] barMetrics:UIBarMetricsDefault];
                    for (NSUInteger j = 0; j < count; j++) {
                        [segments setDividerImage:clear forLeftSegmentState:states[i]
                            rightSegmentState:states[j] barMetrics:UIBarMetricsDefault];
                    }
                }
                objc_setAssociatedObject(segments, &kReactionSegmentsCleared, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            SGRHoldClear(segments);
            if (segments.layer.backgroundColor) segments.backgroundColor = UIColor.clearColor;
            segments.opaque = NO;
            segments.layer.opaque = NO;
        }
    }
}

%ctor {
    if (!SGRedesignedUI() || !SGBelowiOS26() || !SGUseLegacyGlass()) return;
    Class segmentHeader = NSClassFromString(@"_TtC42PodcastInteractivity_ReactionSheetPageImplP33_1FC8E7DA87679E57628C5D86FE49AC3626SegmentHeaderContainerView");
    SGRPassView(segmentHeader, ^(UIView *view) { clearReactionSegments(view); });
    SGRPassSwiftController(@"PodcastInteractivity_ReactionSheetPageImpl", @"ReactionSheetPageViewController", ^(UIViewController *controller) {
        SGForEachView(controller.viewIfLoaded, ^(UIView *view) {
            if ([view isKindOfClass:segmentHeader]) clearReactionSegments(view);
        });
    });
    Class quickRow = NSClassFromString(@"_TtC18EmojiPicker_ECMKitP33_BC61FCBCFDC833005626E852F5E9987120ReactionRowContainer");
    SGRPassView(quickRow, ^(UIView *row) { dressQuickReactionRow(row); });
    SGRPassSwiftController(@"PodcastInteractivity_ECMKit", @"ModalReactionPickerViewController", ^(UIViewController *controller) {
        SGForEachView(controller.viewIfLoaded, ^(UIView *v) {
            if ([v isKindOfClass:quickRow]) dressQuickReactionRow(v);
        });
    });
    Class container = SGRSwiftClass(@"PodcastInteractivity_BottomSheetKit", @"BottomSheetContainerView");
    if (!container) return;
    sg_commentsLoadingController = SGRSwiftClass(@"PodcastInteractivity_CommentsImpl", @"CommentsLoadingViewController");
    SGRPassView(container, ^(UIView *pane) { dressCommentsSheet(pane); });
    Class footer = NSClassFromString(@"_TtCOOO27PodcastInteractivity_ECMKit14CommentsFooter2UI7Private8FieldRow");
    SGRPassView(footer, ^(UIView *row) { dressCommentsComposer(row); });
    // Content may be installed after the presentation container's first layout.
    SGRControllerPass dressController = ^(UIViewController *c) {
        for (UIView *v = c.viewIfLoaded; v; v = v.superview) {
            if ([v isKindOfClass:container]) {
                dressCommentsSheet(v);
                break;
            }
        }
    };
    SGRPassController(sg_commentsLoadingController, dressController);
    SGRPassSwiftController(@"PodcastInteractivity_CommentsImpl", @"CommentsViewController", dressController);
}
