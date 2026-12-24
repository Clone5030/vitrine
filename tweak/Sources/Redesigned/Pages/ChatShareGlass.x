// Sharing through Messages uses its own modal SPNavigationController, not a
// NavigationUI sheet. Reuse the queue's material on that sheet, then dress
// the searchable field and actions without changing their event targets.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Navigation/StockTabs.h"
#import "Pages.h"

static char kShareSearch, kShareRow, kShareInvite, kGroupName, kCancel;
static char kMoreAction, kCopyAction, kSearchAction;
static char kSelfAvatarGlass, kSelfAvatarTransform, kLegacyShareMaterial;
static char kShareInnerPrepared, kShareOuterPrepared, kChatPresentation;

@interface SGRChatSheetState : NSObject
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic) NSInteger stage;
@end

@implementation SGRChatSheetState
@end

@interface UIViewController (SGRChatSheetURI)
- (id)URI;
@end

static SGRChatSheetState *chatSheetState(UIPresentationController *presentation, BOOL create) {
    SGRChatSheetState *state = objc_getAssociatedObject(presentation, &kChatPresentation);
    if (!state && create) {
        state = [SGRChatSheetState new];
        objc_setAssociatedObject(presentation, &kChatPresentation, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

// These actions are not all in the same Encore hierarchy: some are icon
// buttons, and others are tappable ListRow backings. Select the actual hit
// control, not the text label, so the material and press animation follow it.
static UIView *actionWithText(UIView *label, UIView *root) {
    UIView *fallback = nil;
    for (UIView *v = label; v && v != root; v = v.superview) {
        if (v.bounds.size.width < 28 || v.bounds.size.height < 26 ||
            v.bounds.size.height > 78 || v.bounds.size.width > root.bounds.size.width) continue;
        Class type = v.class;
        BOOL hit = [v isKindOfClass:UIControl.class] ||
            SGClassNamed(type, @"Interactable") || SGClassNamed(type, @"BackingButton") ||
            SGClassNamed(type, @"Button") || SGClassNamed(type, @"ListRow") ||
            [v.accessibilityIdentifier hasSuffix:@".Row"];
        if (hit) return v;
        if (!fallback && (v.gestureRecognizers.count > 0 ||
                          (v.isAccessibilityElement && (v.accessibilityTraits & UIAccessibilityTraitButton))))
            fallback = v;
    }
    return fallback;
}

static void glassNamedActions(UIView *root) {
    if (!root) return;
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];
    SGForEachView(root, ^(UIView *view) {
        NSString *name = nil;
        if ([view isKindOfClass:UILabel.class]) name = ((UILabel *)view).text;
        if (!name.length) name = view.accessibilityLabel;
        if (!name.length) return;
        NSString *lower = [name.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        const void *key = NULL;
        if ([lower containsString:@"copy link"] || [lower isEqualToString:@"copy invite link"] || SGSpotifySays(name, @"Copy link"))
            key = &kCopyAction;
        else if ([lower isEqualToString:@"more"] || [lower hasPrefix:@"more options"] || SGSpotifySays(name, @"More"))
            key = &kMoreAction;
        else if ([lower isEqualToString:@"search"] || [lower hasPrefix:@"search people"] ||
                 [lower hasPrefix:@"search for people"] || SGSpotifySays(name, @"Search"))
            key = &kSearchAction;
        if (!key) return;
        UIView *button = actionWithText(view, root);
        if (!button) return;
        NSValue *identity = [NSValue valueWithNonretainedObject:button];
        if ([seen containsObject:identity]) return;
        [seen addObject:identity];
        UIView *glass = SGRGlassFlatBox(button, key, NO);
        if (!glass) return;
        // Do not leave Encore's 100% opaque backing over the new glass.
        if (button.layer.backgroundColor && CGColorGetAlpha(button.layer.backgroundColor) > 0.15)
            button.layer.backgroundColor = NULL;
        if (button.backgroundColor && CGColorGetAlpha(button.backgroundColor.CGColor) > 0.15)
            button.backgroundColor = UIColor.clearColor;
        SGRUnclipUpTo(button, ^BOOL(UIView *ancestor) {
            return [ancestor isKindOfClass:UICollectionView.class] || ancestor == root;
        });
    });
}

// New message has a 48pt icon and a separate 402pt hit-test row for
// Create group and the signed-in user. The row is not meant to be glass:
// earlier named-action matching glassed the full 402pt button (and sometimes
// its outer ElementContentView). Keep only the icon/FaceStackView glass.
// Clean old backing views on reused cells without touching the native button,
// other list rows, or their actions.
static void removeWideGlassFromShareRow(UIView *row) {
    if (!row || row.bounds.size.width < 280) return;
    UIView *owner = row;
    for (NSUInteger depth = 0; owner && depth < 3; ++depth, owner = owner.superview) {
        NSArray<UIView *> *children = [owner.subviews copy];
        for (UIView *child in children) {
            Class type = child.class;
            if (!SGClassEndsWith(type, @"LegacyGlassView") &&
                !SGClassEndsWith(type, @"SGGlassView") &&
                !SGClassIs(type, @"SGLegacyGlassView")) continue;
            if (child.bounds.size.width < 280 ||
                fabs(child.bounds.size.width - row.bounds.size.width) > 3) continue;
            [child removeFromSuperview];
        }
        if ([owner isKindOfClass:UICollectionViewCell.class]) break;
    }
}

static void glassAction(UIView *row, const void *key) {
    if (!row) return;
    __block UIView *box = nil;
    SGForEachView(row, ^(UIView *v) {
        if (![v isMemberOfClass:UIView.class] || fabs(v.bounds.size.width - 48) > 2 ||
            fabs(v.bounds.size.height - 48) > 2) return;
        __block BOOL icon = NO;
        SGForEachView(v, ^(UIView *child) {
            if (SGClassNamed(child.class, @"SPTEncoreIconView") ||
                [child isKindOfClass:UIImageView.class]) icon = YES;
        });
        if (icon) box = v; // closest 48pt plate to the real glyph
    });
    // Do not dress the full-width InviteLink.Row as a 390pt glass capsule.
    // Its only intended lens is the 48pt icon; a row laid out before the
    // icon exists must simply be handled by a later pass.
    if (!box) return;
    SGRGlassFlatBox(box, key, NO);
    box.backgroundColor = UIColor.clearColor;
    box.layer.backgroundColor = NULL;
    SGRHoldClear(box);
    SGRUnclipUpTo(box, ^BOOL(UIView *v) { return [v isKindOfClass:UICollectionView.class]; });
}

static Class sg_chatShareClass;

static BOOL isOnSharePage(UIView *view) {
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:sg_chatShareClass]) return YES;
    }
    return NO;
}

static BOOL isOwnRow(UIView *row) {
    for (NSString *you in SGSpotifyWords(@"(you)")) if ([row.accessibilityLabel containsString:you]) return YES;
    return NO;
}

// The self row has a 48pt FaceStackView containing its own AvatarView.
// Keep the real image/initials, inset only that content so the same 48pt
// material as Create group remains visible around it. Do not glass the row.
static void dressSelfAvatar(UIView *stack, BOOL onSharePage) {
    if (!SGUseLegacyGlass() || !stack) return;
    UIView *row = nil;
    for (UIView *v = stack.superview; v; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:@"User.Row.Chat"]) { row = v; break; }
        if ([v isKindOfClass:UICollectionViewCell.class]) break;
    }
    BOOL own = (onSharePage || (row && isOnSharePage(row))) && isOwnRow(row) &&
        fabs(stack.bounds.size.width - 48) <= 2 && fabs(stack.bounds.size.height - 48) <= 2;
    UIView *avatar = nil;
    NSUInteger count = 0;
    for (UIView *sub in stack.subviews) {
        if (!SGClassEndsWith(sub.class, @"AvatarView")) continue;
        avatar = sub; count++;
    }
    own = own && count == 1;
    UIView *old = objc_getAssociatedObject(stack, &kSelfAvatarGlass);
    if (!own) {
        [old removeFromSuperview];
        if (old) objc_setAssociatedObject(stack, &kSelfAvatarGlass, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *sub in stack.subviews) {
        NSValue *saved = objc_getAssociatedObject(sub, &kSelfAvatarTransform);
        if (!saved) continue;
        if (own && sub == avatar) continue;
        sub.layer.sublayerTransform = saved.CATransform3DValue;
        objc_setAssociatedObject(sub, &kSelfAvatarTransform, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!own) return;
    SGRGlassCapsuleInside(stack, &kSelfAvatarGlass, stack.bounds.size, NO);
    // Scale the avatar's drawing, not its frame or its hit target. Its native
    // background layer and photo stay together, and cell layout stays 48pt.
    NSValue *saved = objc_getAssociatedObject(avatar, &kSelfAvatarTransform);
    if (!saved) {
        saved = [NSValue valueWithCATransform3D:avatar.layer.sublayerTransform];
        objc_setAssociatedObject(avatar, &kSelfAvatarTransform, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CATransform3D inset = CATransform3DScale(saved.CATransform3DValue, 2.0/3.0, 2.0/3.0, 1);
    if (!CATransform3DEqualToTransform(avatar.layer.sublayerTransform, inset)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        avatar.layer.sublayerTransform = inset;
        [CATransaction commit];
    }
}

static void dressSelfRow(UIView *row) {
    if (![row.accessibilityIdentifier isEqualToString:@"User.Row.Chat"]) return;
    if (isOwnRow(row)) removeWideGlassFromShareRow(row);
    if (!SGUseLegacyGlass()) return;
    SGForEachView(row, ^(UIView *v) {
        if (SGClassEndsWith(v.class, @"FaceStackView")) dressSelfAvatar(v, YES);
    });
}

// The actual presented controller is the MusicAppPageHosting ancestor, not
// the nested SPNavigationController. Scope early preparation to that UIKit
// page-sheet so the drawer and main window never lose their background.
static UIPresentationController *sharePresentation(UIViewController *c) {
    for (UIViewController *v = c; v; v = v.parentViewController) {
        if (!v.presentingViewController && !v.isBeingPresented) continue;
        UIPresentationController *pc = v.presentationController;
        if (pc.presentedViewController == v &&
            SGClassIs(pc.class, @"_UIPageSheetPresentationController")) return pc;
    }
    return nil;
}

static UIView *nativeSharePane(UIView *root, UIPresentationController *pc) {
    if (!pc) return SGRSheetPaneOf(root);
    UIView *presented = pc.presentedViewController.viewIfLoaded;
    UIView *container = pc.containerView;
    if (!presented || !container || (root != presented && ![root isDescendantOfView:presented])) return nil;
    // The wrapper exists before root.window is set. Use the actual presentation
    // container as the boundary, not the window or a guessed sheet height.
    for (UIView *v = presented; v && v != container; v = v.superview) {
        if (![v isDescendantOfView:container]) break;
        if (!SGClassIs(v.superview.class, @"UIDropShadowView")) continue;
        if (v.bounds.size.width > 1 && v.bounds.size.height > 1) return v;
    }
    return nil;
}

static void holdShareBacking(UIView *view) {
    if (!view) return;
    SGRHoldClear(view);
    if (view.backgroundColor && ![view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = UIColor.clearColor;
    if (view.layer.backgroundColor) view.layer.backgroundColor = NULL;
    if (view.opaque) view.opaque = NO;
    if (view.layer.opaque) view.layer.opaque = NO;
}

static void clearNativeShareSurfaces(UIView *view, UIView *pane, NSUInteger depth) {
    if (!view || depth > 12 || [view isKindOfClass:SGLegacyGlassView.class] ||
        [view isKindOfClass:UIVisualEffectView.class]) return;
    if (view.bounds.size.width < pane.bounds.size.width - 2) return;
    BOOL surface = SGRIsSheetSurface(view.layer.backgroundColor) || SGRIsSheetSurface(view.backgroundColor.CGColor);
    if (surface) {
        view.backgroundColor = UIColor.clearColor; view.layer.backgroundColor = NULL;
        SGRHoldClear(view);
    }
    if (view.opaque) { view.opaque = NO; view.layer.opaque = NO; }
    if ([view isKindOfClass:UIScrollView.class]) {
        // The full-width list can receive its native grey after viewDidLoad.
        holdShareBacking(view);
        return;
    }
    for (UIView *sub in view.subviews) clearNativeShareSurfaces(sub, pane, depth+1);
}

// Save in attaches the material to the sheet container while its loader is
// still present. New message uses a different UIKit wrapper but follows the
// same ownership rule: one glass pane, independent of the content's lifetime.
static void prepareLegacyShareHost(UIPresentationController *pc, SGRChatSheetState *state) {
    if (!SGUseLegacyGlass() || !pc) return;
    UIViewController *host = pc.presentedViewController;
    UIView *presented = host.viewIfLoaded;
    if (!presented) return;
    UIViewController *chat = state.page;
    UIView *root = chat.viewIfLoaded;
    UIView *outer = nativeSharePane(presented, pc);
    UIView *glass = outer ? objc_getAssociatedObject(outer, &kLegacyShareMaterial) : nil;
    NSInteger nextStage = root ? 2 : 1;
    BOOL sameStage = state.stage == nextStage;
    // UIKit can lay out the presenting sheet while its child animates. Each
    // presentation owns a material; only the front sheet owns the global paint
    // watcher. Never let a background sheet repeatedly claim that watcher.
    UIViewController *childSheet = host.presentedViewController;
    UIPresentationController *childPC = childSheet.presentationController;
    BOOL coveredByChat = childPC && childPC != pc &&
        chatSheetState(childPC, NO) &&
        !childSheet.isBeingDismissed;
    BOOL ownsPaint = !coveredByChat;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    holdShareBacking(presented);
    // These are the template/loader roots, not the spinner glyph itself.
    // Clear them even before they receive their final dimensions.
    for (UIViewController *child in host.childViewControllers) {
        if (!SGClassNamed(child.class, @"LoadableTemplateViewController")) continue;
        holdShareBacking(child.viewIfLoaded);
        for (UIViewController *loader in child.childViewControllers) {
            if (SGClassNamed(loader.class, @"SpinnerLoadingView")) holdShareBacking(loader.viewIfLoaded);
        }
    }
    if (root) holdShareBacking(root);
    // The loader and shadow wrapper may receive their opaque backing before
    // the template has nonzero bounds. Hold their structural paint now.
    if (!sameStage || nextStage == 1) {
        UIView *loaderView = SGFirstView(presented, ^BOOL(UIView *v) {
            return [v.accessibilityIdentifier isEqualToString:@"PageLoader.LoadingView"];
        });
        holdShareBacking(loaderView);
    }
    if (outer && SGClassIs(outer.superview.class, @"UIDropShadowView"))
        holdShareBacking(outer.superview);
    UIView *boundary = outer ?: presented;
    UIView *spine = root ?: presented;
    if (spine == boundary || [spine isDescendantOfView:boundary]) {
        for (UIView *v = spine; v; v = v.superview) {
            holdShareBacking(v);
            if (v == boundary) break;
        }
    }
    // Even on an otherwise unchanged layout a new spinner can have joined
    // the host. Clear the structural roots above first, then skip the sweep.
    if (sameStage && glass && glass.superview == outer &&
        (coveredByChat || sgr_sheetChromeRoot == outer) && CGRectEqualToRect(glass.frame, outer.bounds)) {
        [CATransaction commit];
        return;
    }
    if (presented.bounds.size.width > 1) clearNativeShareSurfaces(presented, presented, 0);
    if (outer) {
        UIView *pane = chat.navigationController.presentationController.presentedView;
        if (!pane) pane = chat.navigationController.view.superview;
        if (pane && pane != outer && [pane isDescendantOfView:outer] && !objc_getAssociatedObject(pane, &kShareInnerPrepared)) {
            SGRRemoveSheetGlass(pane);
            objc_setAssociatedObject(pane, &kShareInnerPrepared, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            holdShareBacking(pane);
        }
        if (!glass || glass.superview != outer || (ownsPaint && sgr_sheetChromeRoot != outer) ||
            !CGRectEqualToRect(glass.frame, outer.bounds)) {
            UIView *priorPaintRoot = sgr_sheetChromeRoot;
            glass = SGRGlassSheetView(outer);
            if (glass) objc_setAssociatedObject(outer, &kLegacyShareMaterial, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (coveredByChat && priorPaintRoot && priorPaintRoot != outer)
                SGRSetSheetPaintRoot(priorPaintRoot);
        }
        if (glass) {
            SGRDimSheetGlass(glass, 0.52);
            if (!sameStage) {
                state.stage = nextStage;
            }
        }
        if (!outer.clipsToBounds) outer.clipsToBounds = YES;
        clearNativeShareSurfaces(outer, outer, 0);
    }
    [CATransaction commit];
}

static void prepareLegacyShareSheet(UIViewController *c) {
    if (!SGUseLegacyGlass()) return;
    UIView *root = c.viewIfLoaded;
    if (!root) return;
    // Before attachment there is no stable pane yet. Clear the page itself,
    // but do not create an inner temporary material that will be replaced.
    holdShareBacking(root);
    UIPresentationController *pc = sharePresentation(c);
    if (pc) {
        SGRChatSheetState *state = chatSheetState(pc, YES);
        state.page = c;
        prepareLegacyShareHost(pc, state);
        return;
    }
    // Some share entry points use Spotify's own sheet rather than UIKit's
    // page sheet. Preserve that existing path and never glass a bare root.
    UIView *outer = SGRSheetPaneOf(root);
    if (!outer) return;
    for (UIView *v = root; v; v = v.superview) {
        holdShareBacking(v);
        if (v == outer) break;
    }
    UIView *pane = c.navigationController.presentationController.presentedView;
    if (!pane) pane = c.navigationController.view.superview;
    if (pane && pane != outer && [pane isDescendantOfView:outer] && !objc_getAssociatedObject(pane, &kShareInnerPrepared)) {
        SGRRemoveSheetGlass(pane);
        objc_setAssociatedObject(pane, &kShareInnerPrepared, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        holdShareBacking(pane);
    }
    UIView *glass = SGRGlassSheetView(outer);
    if (glass) SGRDimSheetGlass(glass, 0.52);
    clearNativeShareSurfaces(outer, outer, 0);
}

static void shareGlass(UIViewController *c) {
    UIView *root = c.viewIfLoaded;
    if (!root) return;
    UIView *pane = c.navigationController.presentationController.presentedView;
    if (!pane) pane = c.navigationController.view.superview;
    BOOL legacy = SGUseLegacyGlass();
    UIView *outer = SGRSheetPaneOf(root);
    if (legacy) {
        prepareLegacyShareSheet(c);
        if (root.bounds.size.width > 1) clearNativeShareSurfaces(root, root, 0);
    } else if (!legacy && outer && pane && pane != outer) {
        // The sheet owns one glass pane. In Round 7 the inner navigation
        // container's glass was torn down on EVERY viewDidLayoutSubviews,
        // restoring its solid fill in between frames: light/dark flashing.
        // Strip it once, and keep that same container permanently clear.
        if (!objc_getAssociatedObject(pane, &kShareInnerPrepared)) {
            SGRRemoveSheetGlass(pane);
            objc_setAssociatedObject(pane, &kShareInnerPrepared, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        pane.backgroundColor = UIColor.clearColor;
        pane.layer.backgroundColor = NULL;
        SGRHoldClear(pane);
        if (!objc_getAssociatedObject(outer, &kShareOuterPrepared)) {
            UIView *glass = SGRGlassSheetChrome(outer);
            if (glass) SGRDimSheetGlass(glass, 0.52);
            objc_setAssociatedObject(outer, &kShareOuterPrepared, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // Never create a temporary glass pane on the navigation wrapper before
    // the actual NavigationUI sheet has been attached. The old fallback made
    // the first appearance alternate between the two material surfaces.
    // This modal owns an SPNavigationBar and a separate blurred backing strip;
    // hiding _UIBarBackground alone leaves that strip visible.
    UIView *blur = SGRBarBlurOf(c.navigationController);
    UINavigationBar *bar = c.navigationController.navigationBar;
    // In these shallow sheets the navigation row hugs the very top curve.
    // Move the WHOLE row (Cancel and centred heading together) below that
    // curve; never extend Cancel's glass beyond the sheet's upper corner.
    CGAffineTransform lower = CGAffineTransformMakeTranslation(0, 12);
    if (bar && !CGAffineTransformEqualToTransform(bar.transform, lower))
        bar.transform = lower;
    // In the modal's SPNavigationController the blur sometimes lives beside
    // the bar, deeper than the ordinary page-bar lookup searches.
    for (UIView *sibling in bar.superview.subviews) {
        if (![sibling isMemberOfClass:UIView.class] ||
            sibling.bounds.size.height < 44 || sibling.bounds.size.height > 100 ||
            fabs(sibling.bounds.size.width - bar.bounds.size.width) > 2) continue;
        for (UIView *inner in sibling.subviews) {
            if ([inner isKindOfClass:UIVisualEffectView.class]) {
                blur = sibling;
                break;
            }
        }
        if (blur == sibling) break;
    }
    if (blur) {
        if (!blur.layer.mask) blur.layer.mask = [CALayer layer];
        if (blur.alpha != 0) blur.alpha = 0;
        blur.userInteractionEnabled = NO;
    }
    UIView *opaqueBar = SGRChildNamed(bar, @"_UIBarBackground");
    if (opaqueBar && opaqueBar.alpha != 0) opaqueBar.alpha = 0;
    UIView *field = SGRFindByIdentifier(root, @"Components.ChatShareHeader.Private.SearchField", &kShareSearch);
    if (field && field.bounds.size.height > 1) {
        SGRGlassFillBox(field, &kShareSearch, YES);
        field.backgroundColor = UIColor.clearColor;
        field.layer.backgroundColor = NULL;
        SGRHoldClear(field);
        SGRUnclipUpTo(field, ^BOOL(UIView *v) { return v == root; });
    }
    // The second step inserts a Group name Encore field between Search and the
    // contacts list. Its rectangular grey backdrop becomes a search-like pill.
    UIView *groupName = SGRFindByIdentifier(root, @"Components.UI.ChatGroupInputSharePage", &kGroupName);
    if (groupName && groupName.bounds.size.height > 1) {
        SGRGlassFillBox(groupName, &kGroupName, YES);
        groupName.backgroundColor = UIColor.clearColor;
        groupName.layer.backgroundColor = NULL;
        SGRHoldClear(groupName);
        SGRUnclipUpTo(groupName, ^BOOL(UIView *v) { return v == root; });
        // The real EncoreTextField is a private mangled Swift subclass, not
        // named "EncoreTextField" exactly. Clear its inset background too.
        SGForEachView(groupName, ^(UIView *sub) {
            if (SGClassEndsWith(sub.class, @"EncoreTextField")) {
                sub.backgroundColor = UIColor.clearColor;
                sub.layer.backgroundColor = NULL;
                SGRHoldClear(sub);
            }
        });
        // Unlike the field, this is a 48pt solid band spanning the whole
        // modal. It otherwise shows as a dark rectangle behind the capsule.
        UIView *band = groupName.superview.superview;
        if ([band isMemberOfClass:UIView.class] &&
            fabs(band.bounds.size.width - root.bounds.size.width) < 2 &&
            band.bounds.size.height >= 40 && band.bounds.size.height <= 56) {
            band.backgroundColor = UIColor.clearColor;
            band.layer.backgroundColor = NULL;
            SGRHoldClear(band);
        }
    }
    glassAction(SGRFindByIdentifier(root, @"CreateGroup.Row", &kShareRow), &kShareRow);
    glassAction(SGRFindByIdentifier(root, @"InviteLink.Row", &kShareInvite), &kShareInvite);
    glassNamedActions(root);
    // All list rows stay unglassed; the self recipient gets only its avatar disc.
    UIView *create = SGRFindByIdentifier(root, @"CreateGroup.Row", &kShareRow);
    removeWideGlassFromShareRow(create);
    SGForEachView(root, ^(UIView *v) { dressSelfRow(v); });
    // In Add people the Cancel navigation action is an Encore tertiary text
    // button, not the standard UIKit back control.
    UIView *content = SGRChildNamed(bar, @"_UINavigationBarContentView");
    UIView *cancel = SGRBarStackButton(content, YES);
    if (SGSpotifySays(cancel.accessibilityLabel, @"Cancel") && cancel.bounds.size.height > 1) {
        SGRUnclipUpTo(cancel, ^BOOL(UIView *v) { return v.superview == bar; });
        cancel.backgroundColor = UIColor.clearColor;
        cancel.layer.backgroundColor = NULL;
        SGRHoldClear(cancel);
        if (legacy) {
            UIView *old = objc_getAssociatedObject(cancel, &kCancel);
            [old removeFromSuperview];
            objc_setAssociatedObject(cancel, &kCancel, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            UIView *glass = SGRGlassCapsuleInside(cancel, &kCancel,
                CGSizeMake(MAX(64, cancel.bounds.size.width + 16), 44), NO);
            if (glass) SGRGlassSetFilm(glass, YES, 22);
        }
    }
}

// The share actions are reused list cells. Dress their actual backing buttons on
// the first layout, not after the share controller eventually lays out again.
static void dressEarlyShareAction(UIView *view) {
    NSString *identifier = view.accessibilityIdentifier;
    if ([identifier isEqualToString:@"User.Row.Chat"]) {
        if (isOnSharePage(view)) dressSelfRow(view);
    } else if ([identifier isEqualToString:@"CreateGroup.Row"])
        glassAction(view, &kShareRow);
    else if ([identifier isEqualToString:@"InviteLink.Row"])
        glassAction(view, &kShareInvite);
    else if ([identifier containsString:@"ChatShare"] ||
             [identifier containsString:@"CopyLink"] || [identifier containsString:@"InviteLink"])
        glassNamedActions(view);
}

// The page host already has its Spotify route when it presents the loader.
static BOOL isChatShareRoute(UIViewController *host) {
    if (![host respondsToSelector:@selector(URI)]) return NO;
    id uri = [host URI];
    if ([uri isKindOfClass:NSURL.class]) uri = [uri absoluteString];
    if (![uri isKindOfClass:NSString.class]) return NO;
    NSArray<NSString *> *parts = [uri componentsSeparatedByString:@":"];
    if (parts.count < 2 || ![parts[0] isEqualToString:@"spotify"]) return NO;
    return [parts[1] isEqualToString:@"chat-share"] || [parts[1] isEqualToString:@"chat-share-create-group"];
}

static void prepareChatHost(UIViewController *host, BOOL opening) {
    if ((!host.isBeingPresented && !host.presentingViewController) || host.isBeingDismissed) return;
    UIPresentationController *pc = host.presentationController;
    if (pc.presentedViewController != host || !SGClassIs(pc.class, @"_UIPageSheetPresentationController")) return;
    SGRChatSheetState *state = chatSheetState(pc, NO);
    if (!state && (opening || host.isBeingPresented) && isChatShareRoute(host)) state = chatSheetState(pc, YES);
    if (state) prepareLegacyShareHost(pc, state);
}

%group SGRLegacyChatShareOpening
%hook SGRChatShareOpeningPage
- (void)viewDidLoad {
    %orig;
    prepareLegacyShareSheet((UIViewController *)self);
}
%end
%end

%group SGRLegacyChatShareHost
%hook SGRChatSharePageHost
- (void)viewWillAppear:(BOOL)animated {
    prepareChatHost((UIViewController *)self, YES);
    %orig;
    prepareChatHost((UIViewController *)self, YES);
}
- (void)viewDidLayoutSubviews {
    %orig;
    prepareChatHost((UIViewController *)self, NO);
}
%end
%end

%ctor {
    if (!SGRedesignedUI()) return;
    if (!SGBelowiOS26()) return;
    Class row = SGRSwiftClass(@"LegacyUI_ECMCoreKit", @"InteractableLayoutBackingButton");
    if (row) SGRPassView(row, ^(UIView *view) { dressEarlyShareAction(view); });
    sg_chatShareClass = SGRSwiftClass(@"Campfire_SharePageImpl", @"ChatSharePageViewController");
    if (SGUseLegacyGlass() && sg_chatShareClass) {
        Class stack = NSClassFromString(@"_TtCE14Encore_FaceKitO16EncoreFoundation6Encore13FaceStackView");
        if (stack) SGRPassView(stack, ^(UIView *view) { dressSelfAvatar(view, NO); });
        %init(SGRLegacyChatShareOpening, SGRChatShareOpeningPage = sg_chatShareClass);
        Class host = SGRSwiftClass(@"Navigation_PageAPIIntegrationImpl", @"MusicAppPageHostingViewController");
        if (host) %init(SGRLegacyChatShareHost, SGRChatSharePageHost = host);
    }
    SGRPassSwiftController(@"Campfire_SharePageImpl", @"ChatSharePageViewController", ^(UIViewController *c) { shareGlass(c); });
}
