// Search redesign: the Browse page's header the way Home has it (Redesigned/Home/HomeHeader.x). A large title at the
// leading edge in place of Spotify's small one; the avatar that opens the side drawer at the trailing edge; the camera
// that scans Spotify codes is optional. The scrim Spotify lays behind the header goes, the soft scroll edge
// (Kit/SGREdgeEffect.x) being what keeps the header clear of the cards scrolling under it. The page's layout pass also
// closes the gap the collapsed sections leave (SearchSections.x).
//
// Tree (trees/clean/search/01.txt:376-427): BrowsePageViewController's view holds the list (id=BrowsePage.ContentScrollView),
// a 402x216 UIView around Reprise_LiquidGlassKit LiquidGlass.GradientView (the scrim), and at {0, 62} the header's
// ElementView 402x124: a vertical UIStackView {16, 0} 370x108 of the toolbar row and the search field. The toolbar row
// is a UIStackView id=SearchToolBar.Header 370x48 of ListeningActivity_ElementsKit.AdaptiveFaceContainer {0, 7} 32x34
// (the avatar), SPTEncoreLabel id=SearchHeaderFind.HeaderLabel {40, 0} 278x48 ("Search", 21pt), the camera
// (id=SearchToolBar.AccessoryItem.ScannablesButton) and a hidden accessory button.
//
// Scrolled, Spotify slides the header up 56pt and fades the toolbar row out (03.txt:647-651, a=0.00), keeping the search
// field. So the title goes into that row as a subview the stack does not arrange: it slides and fades with the row, and
// its avatar moves to the trailing edge by the row's layout direction, as on Home. The title's text is Spotify's own
// label's, so it follows the app's language.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Search.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRGlass.h"

// Layout passes without the header before that is logged.
static const NSUInteger kMissesLogged = 60;

static char kTitleKey, kFaceGlassKey, kFollowerKey, kHeaderGroupKey, kFieldKey;
// The header's pill, sized as Home's and the Library's (HomeHeader.x): 44pt tall, the avatar's centre half that in
// from its end, the camera's 48pt before it, which is 32pt from the avatar's edge.
static const CGFloat kPillHeight = 44, kPillPad = 6, kPillFaceGap = 32;

// Spotify's field stands 12pt under the header row, 4pt lower than the Library's chips and Home's first tile.
static const CGFloat kFieldLift = 4;

static __weak UICollectionView *sg_list;
static __weak UIStackView *sg_row;
static __weak UIView *sg_scrim;

static void vanish(UIView *view) {
    if (!view) return;
    if (view.alpha != 0) view.alpha = 0;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    if (!view.accessibilityElementsHidden) view.accessibilityElementsHidden = YES;
}

// `marker` is a literal (SGClassNamed).
static UIView *childNamed(UIView *host, NSString *marker) {
    for (UIView *sub in host.subviews) {
        if (SGClassNamed(sub.class, marker)) return sub;
    }
    return nil;
}

// A depth first search that leaves the list out: the header and the scrim sit beside it, and its cells are hundreds of views.
static UIView *findOutsideList(UIView *view, NSString *identifier) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class]) continue;
        if ([sub.accessibilityIdentifier isEqualToString:identifier]) return sub;
        UIView *found = findOutsideList(sub, identifier);
        if (found) return found;
    }
    return nil;
}

// The page's parts, found once per page: the page lays out on every step of its header sliding. A miss costs a walk of the
// header alone, so the page keeps looking while it loads.
static BOOL findParts(UIView *view) {
    if (sg_row && sg_list && [sg_row isDescendantOfView:view] && [sg_list isDescendantOfView:view]) return YES;
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class] && [sub.accessibilityIdentifier isEqualToString:SGRSearchListIdentifier]) {
            sg_list = (UICollectionView *)sub;
        }
        UIView *scrim = childNamed(sub, @"GradientView");
        if (scrim) sg_scrim = scrim;
    }
    UIView *row = findOutsideList(view, @"SearchToolBar.Header");
    sg_row = [row isKindOfClass:UIStackView.class] ? (UIStackView *)row : nil;
    if (sg_row && sg_list) return YES;
    static NSUInteger misses;
    if (++misses == kMissesLogged) {
        SGLog(@"redesign search: page parts not found in %lu passes (toolbar row %@, list %@), the header left as Spotify's",
              (unsigned long)misses, sg_row ? @"found" : @"missing", sg_list ? @"found" : @"missing");
    }
    return NO;
}

static NSString *titleText(UIStackView *row) {
    UIView *label = nil;
    for (UIView *part in row.arrangedSubviews) {
        if ([part.accessibilityIdentifier isEqualToString:@"SearchHeaderFind.HeaderLabel"]) label = part;
    }
    for (UIView *sub in label.subviews) {
        if ([sub isKindOfClass:UILabel.class] && ((UILabel *)sub).text.length) return ((UILabel *)sub).text;
    }
    return @"Search";
}

static UILabel *titleIn(UIStackView *row) {
    UILabel *title = objc_getAssociatedObject(row, &kTitleKey);
    if (!title) {
        title = [UILabel new];
        title.textColor = SGRPrimary();
        title.accessibilityTraits = UIAccessibilityTraitHeader;
        title.adjustsFontSizeToFitWidth = YES;
        title.minimumScaleFactor = 0.6;
        title.userInteractionEnabled = NO;
        objc_setAssociatedObject(row, &kTitleKey, title, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (title.superview != row) [row addSubview:title];
    return title;
}

// The header's own block, the ElementView the toolbar row and the field sit in, a child of the page beside the list:
// Spotify paints it black, so the field scrolled over the cards stood on a black band rather than on glass alone. Its
// fill is taken off, the view's own colour too (a view puts that back on its layer), and the block is held clear. The
// page behind it is black already.
static void clearHeaderBlock(UIStackView *row, UIView *page) {
    UIView *block = row;
    while (block.superview && block.superview != page) block = block.superview;
    if (!block || block == row || block.superview != page) return;
    // This block only, not its class: the ElementView class may be other screens' too.
    static __weak UIView *held;
    if (held != block) {
        held = block;
        SGRHoldClear(block);
        SGLog(@"redesign search: the header's block (%@) held clear", NSStringFromClass(block.class));
    }
    if (block.backgroundColor) block.backgroundColor = nil;
    if (SGIsVisibleColor(block.layer.backgroundColor)) block.layer.backgroundColor = NULL;
}

// The plate Spotify lays over the top of the page behind the status bar: a plain view the page's width and the status
// bar's height (48pt on a 414pt phone), black, the page's last child, over the list. It goes the way the header's block
// does, so only the field's glass stands over the cards as they scroll under it.
static void clearStatusPlate(UIView *page) {
    CGFloat width = page.bounds.size.width;
    for (UIView *sub in page.subviews) {
        if (object_getClass(sub) != UIView.class || sub.frame.origin.y > 0.5 || fabs(sub.bounds.size.width - width) > 0.5) continue;
        if (sub.bounds.size.height < 1 || sub.bounds.size.height > 80) continue;
        SGRHoldClear(sub);
        if (sub.backgroundColor) sub.backgroundColor = nil;
        if (SGIsVisibleColor(sub.layer.backgroundColor)) sub.layer.backgroundColor = NULL;
    }
}

// The title and the avatar scroll away with the page, as Home's do (HomeHeader.x, followScroll): they rise with what is
// under them and fade over the row's height. Spotify slid and faded the row itself on earlier builds; on this one it
// stays, and with the black plate gone (clearStatusPlate) the two stood over the cards scrolling under them.
// Legacy glass and the foreground use the same scroll phase. A native blur
// fallback uses a single visibility transition for both, without fading its ancestor.
static __weak UIView *sg_face;
static BOOL sg_faceGlassShown = YES;
static __weak UIView *sg_camera;
static __weak UIView *sg_headerPane;
static NSMapTable<UIView *, NSNumber *> *sg_faceContentBase, *sg_faceContentApplied;

// UIVisualEffectView must not be faded through an ancestor. For the solo
// avatar's native fallback, fade only its foreground siblings, preserving
// each child's original opacity and restoring it when the material changes.
static void restoreFaceContent(void) {
    for (UIView *part in sg_faceContentApplied.keyEnumerator) {
        NSNumber *applied = [sg_faceContentApplied objectForKey:part];
        NSNumber *base = [sg_faceContentBase objectForKey:part];
        if (base && applied && fabs(part.alpha-applied.doubleValue) < 0.001) part.alpha = base.doubleValue;
    }
    [sg_faceContentBase removeAllObjects];
    [sg_faceContentApplied removeAllObjects];
}
static void fadeFaceContent(UIView *face, UIView *glass, CGFloat alpha) {
    if (!sg_faceContentBase) {
        sg_faceContentBase = [NSMapTable weakToStrongObjectsMapTable];
        sg_faceContentApplied = [NSMapTable weakToStrongObjectsMapTable];
    }
    for (UIView *part in face.subviews) {
        if (part == glass || [glass isDescendantOfView:part]) continue;
        NSNumber *base = [sg_faceContentBase objectForKey:part];
        NSNumber *applied = [sg_faceContentApplied objectForKey:part];
        if (!base || !applied || fabs(part.alpha-applied.doubleValue) > 0.001) {
            base = @(part.alpha);
            [sg_faceContentBase setObject:base forKey:part];
        }
        CGFloat target = base.doubleValue * alpha;
        [sg_faceContentApplied setObject:@(target) forKey:part];
        if (part.alpha != target) part.alpha = target;
    }
}

static void rise(UIView *view, CGAffineTransform transform, CGFloat alpha) {
    if (!view) return;
    if (!CGAffineTransformEqualToTransform(view.transform, transform)) view.transform = transform;
    if (view.alpha != alpha) view.alpha = alpha;
}

static void followStockScroll(UIScrollView *list) {
    UIStackView *row = sg_row;
    if (!list || !row || !SGBelowiOS26()) return;
    CGFloat height = MAX(1, row.bounds.size.height);
    CGFloat scrolled = MAX(0, list.contentOffset.y + list.adjustedContentInset.top);
    CGAffineTransform up = CGAffineTransformMakeTranslation(0, -MIN(scrolled, height));
    CGFloat alpha = 1 - MIN(1, scrolled / height);
    rise(objc_getAssociatedObject(row, &kTitleKey), up, alpha);
    UIView *face = sg_face;
    if (!face) return;
    rise(face, up, alpha);
    UIView *camera = sg_camera;
    if (camera) {
        CGAffineTransform position = camera.transform;
        position.ty = up.ty;
        rise(camera, position, alpha);
    }
    BOOL shown = alpha > 0.5;
    UIView *glass = sg_headerPane;
    UIView *pane = glass.superview;
    if (camera && pane && !CGAffineTransformEqualToTransform(pane.transform, up)) pane.transform = up;
    if (glass && shown != sg_faceGlassShown) {
        sg_faceGlassShown = shown;
        [UIView animateWithDuration:0.15 animations:^{ SGRShowGlass(glass, shown); }];
    }
}

static void followScroll(UIScrollView *list) {
    if (!SGHidden(SGRKeyBottomSearch)) {
        restoreFaceContent();
        followStockScroll(list);
        return;
    }
    UIStackView *row = sg_row;
    if (!list || !row || !SGBelowiOS26()) return;
    UILabel *title = objc_getAssociatedObject(row, &kTitleKey);
    // Same distance and scroll phase as HomeHeader.x: the height of the
    // large title, not the height of the taller toolbar stack.
    CGFloat height = MAX(1, title ? title.bounds.size.height : row.bounds.size.height);
    CGFloat scrolled = MAX(0, list.contentOffset.y + list.adjustedContentInset.top);
    CGAffineTransform up = CGAffineTransformMakeTranslation(0, -MIN(scrolled, height));
    CGFloat alpha = 1 - MIN(1, scrolled / height);
    [UIView performWithoutAnimation:^{ rise(title, up, alpha); }];
    UIView *face = sg_face;
    if (!face) return;
    UIView *camera = sg_camera;
    UIView *glass = sg_headerPane;
    BOOL solo = glass && [glass isDescendantOfView:face];
    UIView *holder = camera && glass.superview != row ? glass.superview : nil;
    CGAffineTransform position = camera.transform;
    position.ty = up.ty;
    if (![glass isKindOfClass:UIVisualEffectView.class]) {
        restoreFaceContent();
        // A solo pane is a child of the avatar: it already inherits the
        // opacity of the button. A grouped pane is a sibling, so apply the
        // same alpha explicitly, once, to all three visual components.
        [UIView performWithoutAnimation:^{
            rise(face, up, alpha);
            rise(camera, position, alpha);
            if (holder && !CGAffineTransformEqualToTransform(holder.transform, up)) holder.transform = up;
            CGFloat paneAlpha = solo ? 1 : alpha;
            if (glass && glass.alpha != paneAlpha) glass.alpha = paneAlpha;
        }];
        return;
    }
    BOOL shown = alpha > 0.5;
    CGFloat visible = shown ? 1 : 0;
    if (!solo) restoreFaceContent();
    rise(face, up, face.alpha);
    rise(camera, position, camera.alpha);
    if (holder && !CGAffineTransformEqualToTransform(holder.transform, up)) holder.transform = up;
    void (^apply)(void) = ^{
        if (solo) {
            face.alpha = 1;
            fadeFaceContent(face, glass, visible);
        } else face.alpha = visible;
        if (camera) camera.alpha = visible;
        SGRShowGlass(glass, shown);
    };
    if (shown != sg_faceGlassShown) {
        sg_faceGlassShown = shown;
        [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
    } else apply();
}

static void layoutHeader(UIStackView *row) {
    vanish(sg_scrim);

    UIView *face = nil;
    UIView *camera = nil;
    BOOL codesEnabled = SGFlag(SGRKeySearchSpotifyCodes, NO);
    NSString *text = titleText(row);
    for (UIView *part in row.arrangedSubviews) {
        if (SGRIsAvatar(part) && !face) face = part;
        else if ([part.accessibilityIdentifier isEqualToString:@"SearchToolBar.AccessoryItem.ScannablesButton"]) {
            camera = part;
            if (!codesEnabled) vanish(part);
        } else vanish(part);
    }
    // Against the page's own direction, which puts the avatar, Spotify's first, at the trailing edge.
    BOOL rtl = SGRRightToLeft(row.superview);
    UISemanticContentAttribute turned = rtl ? UISemanticContentAttributeForceLeftToRight : UISemanticContentAttributeForceRightToLeft;
    if (row.semanticContentAttribute != turned) {
        row.semanticContentAttribute = turned;
        [row setNeedsLayout];
    }
    // In a pill the avatar stands in the middle of its end, as on Home and in the Library, and the pill ends at the
    // page's margin, where the row does. With no pill (no camera beside it, on iOS 26) the avatar ends there itself,
    // in line with the search field. Leading: the row runs against the page here (above).
    NSDirectionalEdgeInsets margins = row.layoutMarginsRelativeArrangement ? row.directionalLayoutMargins : NSDirectionalEdgeInsetsZero;
    CGFloat inset = face && ((camera && codesEnabled) || SGBelowiOS26()) ? kPillPad : 0;
    if (face && margins.leading != inset) {
        margins.leading = inset;
        // Or the row's margins take in the status bar as it scrolls under it, and its buttons move apart from the title.
        row.insetsLayoutMarginsFromSafeArea = NO;
        row.directionalLayoutMargins = margins;
        row.layoutMarginsRelativeArrangement = YES;
    }
    [row layoutIfNeeded];
    sg_face = face;
    if (SGBelowiOS26()) {
        face.transform = CGAffineTransformIdentity;
        if (face) face.alpha = 1;
    }

    UILabel *title = titleIn(row);
    // Measure the resting title, not a frame already translated by followScroll.
    if (SGBelowiOS26()) title.transform = CGAffineTransformIdentity;
    if (![title.text isEqualToString:text]) {
        title.text = text;
        title.accessibilityLabel = text;
    }
    UIFont *font = SGRFont(UIFontTextStyleLargeTitle, UIFontWeightBold, UIContentSizeCategoryLarge);
    if (![title.font isEqual:font]) title.font = font;

    // Retain Spotify's original button and action. Its arranged slot is off
    // the left edge after we reverse the row to put the avatar on the right;
    // translate the *button* beside the avatar without altering the stack.
    // A transform preserves hit testing and survives the next SwiftUI layout.
    BOOL grouped = camera && codesEnabled && face;
    if (camera) {
        if (grouped) {
            // From the avatar's edge: with friends listening beside it, it is wider.
            CGFloat x = (rtl ? CGRectGetMaxX(face.frame) + kPillFaceGap : CGRectGetMinX(face.frame) - kPillFaceGap) - camera.bounds.size.width / 2;
            // The arrangeable's own x remains stable before the transform.
            // A different transform from a previous pass is not included in center.
            CGFloat baseX = camera.center.x - camera.bounds.size.width / 2;
            CGAffineTransform translation = CGAffineTransformMakeTranslation(x - baseX, 0);
            if (!CGAffineTransformEqualToTransform(camera.transform, translation)) camera.transform = translation;
            camera.alpha = 1;
            camera.hidden = NO;
            camera.userInteractionEnabled = YES;
            camera.accessibilityElementsHidden = NO;
            [row bringSubviewToFront:camera];
        } else {
            camera.transform = CGAffineTransformIdentity;
        }
    }
    sg_camera = grouped ? camera : nil;
    // The group helper measures in row coordinates. Clear its previous
    // scroll transform BEFORE assigning its resting frame, not afterwards.
    UIView *oldHolder = objc_getAssociatedObject(row, &kHeaderGroupKey);
    if (SGBelowiOS26()) oldHolder.transform = CGAffineTransformIdentity;
    // The camera is wider than the avatar, and its end of the pill is inside it, so both icons stand half the height in.
    CGFloat cameraPad = (kPillHeight - camera.bounds.size.width) / 2;
    UIView *pane = SGRGlassGroupPill(row, grouped ? @[camera, face] : @[], &kHeaderGroupKey, kPillHeight, rtl ? kPillPad : cameraPad, rtl ? cameraPad : kPillPad);
    UIView *facePane = objc_getAssociatedObject(face, &kFaceGlassKey);
    if (pane) {
        facePane.hidden = YES;
        if (!SGHidden(SGRKeyBottomSearch) || pane.superview != row) pane.superview.transform = CGAffineTransformIdentity;
    } else if (face && SGBelowiOS26()) {
        pane = SGRGlassInside(face, &kFaceGlassKey, kPillHeight);
    }
    if (pane != sg_headerPane) {
        restoreFaceContent();
        sg_headerPane = pane;
        sg_faceGlassShown = YES;
        SGRShowGlass(pane, YES);
    }
    CGFloat trailing = face ? CGRectGetMinX(face.frame) - SGRGrid : row.bounds.size.width;
    if (camera && codesEnabled && face) trailing = MIN(trailing, CGRectGetMinX(camera.frame) - SGRGrid);
    CGFloat height = ceil(font.lineHeight);
    CGFloat leading = 0;
    if (rtl) {
        leading = face ? CGRectGetMaxX(grouped ? camera.frame : face.frame) + SGRGrid : 0;
        trailing = row.bounds.size.width;
    }
    CGRect frame = CGRectMake(leading, round(CGRectGetMidY(row.bounds) - height / 2), MAX(0, trailing - leading), height);
    if (!CGRectEqualToRect(title.frame, frame)) title.frame = frame;

    static BOOL logged;
    if (!logged && row.window && CGRectGetMinX(row.frame) >= 0 && row.bounds.size.width > 0) {
        logged = YES;
        SGLog(@"redesign search: toolbar row %@, avatar %@, title %@ \"%@\", scrim %@", NSStringFromCGRect(row.frame),
              face ? NSStringFromCGRect(face.frame) : @"not found", NSStringFromCGRect(frame), text, sg_scrim ? @"found" : @"not found");
    }
}

%group SGRBottomSearchBrowseLifecycle
%hook _TtC21Browse_BrowsePageImpl24BrowsePageViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SGRRefreshSearchPresentation();
}
%end
%end

// With Bottom Search on the field is not on this page, so this is for the field Spotify has there. The wrapper is moved rather than its frame, which its stack sets again on every pass.
static void liftField(UIStackView *row) {
    if (SGBelowiOS26()) return;
    UIView *wrapper = SGFindIdentifier(row.superview.superview, @"SearchHeaderFind.SearchBar", &kFieldKey).superview;
    if (wrapper && wrapper.transform.ty != -kFieldLift) wrapper.transform = CGAffineTransformMakeTranslation(0, -kFieldLift);
}

%hook _TtC21Browse_BrowsePageImpl24BrowsePageViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = ((UIViewController *)self).viewIfLoaded;
    if (!view || !findParts(view)) return;
    if (!SGHidden(SGRKeyBottomSearch)) {
        layoutHeader(sg_row);
        liftField(sg_row);
        if (SGBelowiOS26()) {
            clearHeaderBlock(sg_row, view);
            clearStatusPlate(view);
            SGRFollowOffset(sg_list, &kFollowerKey, ^(UIScrollView *scroll) { followScroll(scroll); });
            followStockScroll(sg_list);
        }
        SGRSearchCloseGap(sg_list);
        SGRSearchSetHostedHeaderGap(sg_list, 0);
        return;
    }
    if (SGBelowiOS26()) {
        // Group geometry is measured untransformed by layoutHeader, then
        // scroll appearance is reapplied in the same nonanimated pass.
        [UIView performWithoutAnimation:^{
            layoutHeader(sg_row);
            if (SGUseLegacyGlass()) followScroll(sg_list);
        }];
        clearHeaderBlock(sg_row, view);
        clearStatusPlate(view);
        SGRFollowOffset(sg_list, &kFollowerKey, ^(UIScrollView *scroll) { followScroll(scroll); });
        if (!SGUseLegacyGlass()) followScroll(sg_list);
    } else layoutHeader(sg_row);
    // The proxy releases the native Browse button's reserved slot.
    UIView *field = SGHidden(SGRKeyBottomSearch) ? findOutsideList(view, @"SearchHeaderFind.SearchBar") : nil;
    CGFloat hostedGap = 0;
    if (SGRLegacyBrowseSearchIsHosted(field)) {
        UIView *slot = field.superview;
        UIView *toolbar = sg_row;
        while (toolbar.superview && toolbar.superview != slot.superview) toolbar = toolbar.superview;
        if (slot.superview && toolbar.superview == slot.superview) {
            hostedGap = CGRectGetHeight(slot.frame) + MAX(0, CGRectGetMinY(slot.frame) - CGRectGetMaxY(toolbar.frame));
        } else hostedGap = CGRectGetHeight(field.bounds);
    }
    SGRSearchCloseGap(sg_list);
    SGRSearchSetHostedHeaderGap(sg_list, hostedGap);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [((UIViewController *)self).viewIfLoaded setNeedsLayout];
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGHidden(SGRKeyBottomSearch)) { %init(SGRBottomSearchBrowseLifecycle); }
    SGRequireClasses(@[
        @"_TtC21Browse_BrowsePageImpl24BrowsePageViewController",
        @"_TtC29ListeningActivity_ElementsKit21AdaptiveFaceContainer",
    ]);
}

// The Search settings switch takes effect on the next Search layout.
SGModRow *SGRSearchCodesRow(void) {
    SGModRow *codes = SGFormerly(SGOptionRow(@"Spotify Codes button", @"Opens the camera to scan a code", SGRKeySearchSpotifyCodes), @"Spotify Codes");
    codes.changed = ^(BOOL enabled) {
        (void)enabled;
        SGPrefsChanged();
        [sg_row setNeedsLayout];
        [sg_row.superview setNeedsLayout];
    };
    return SGAppliesAtOnce(codes);
}
