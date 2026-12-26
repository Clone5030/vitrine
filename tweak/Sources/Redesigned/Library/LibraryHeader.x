// Library redesign: the header of Your Library and of a folder inside it, the way Home and Search have theirs
// (Redesigned/Home/HomeHeader.x, Redesigned/Search/SearchPage.x). A large title at the leading edge, the avatar
// that opens the side drawer at the trailing edge, and the scrim Spotify lays behind the header gone, the soft
// scroll edge (Kit/SGREdgeEffect.x) being what keeps the header clear of the list scrolling under it.
//
// The filter chips under the row stay Spotify's own views and controls. They were taken out when the redesign was
// first built and the header closed up by the 49pt they left, and sorting a library turned out to be something the
// page cannot do without (issue #20); with them back the header keeps the height Spotify gives it and the list
// keeps Spotify's own inset, and there is nothing here to resize or to hold. Only the paint changes: an unselected
// chip's flat grey fill goes (SGRRepaint.x holds it clear when Spotify paints it back) and a glass capsule stands
// behind it, like the header's round buttons; a selected chip is that glass with its own colour over it as a tint
// (SGRSelectedChipPaint), and so is the cross that clears the filters, left of the chips. The header's own backing
// is gone and the list runs up under the chips (clearBacking, raiseList), so the glass has the rows to show; a
// folder's header gets the same, and its Back, ⋯ and + a glass circle each, like the root header's buttons.
//
// Tree (trees/clean/library/03.txt:1159-1247): YourLibraryView holds YourLibraryContentView, the size of the
// page, and after it -- so over it -- YourLibraryHeaderView 402x159.33: LiquidGlass.GradientView (the scrim), a
// 402x48 row at {0, 62} holding an AutoLayoutStackView {8, 0} 390x48 of
// ListeningActivity_ElementsKit.AdaptiveFaceContainer (the avatar, id=Components.UI.SideDrawerButton),
// id=YourLibraryHeader.title ("Your Library", 21pt), a spacer, a hidden id=YourLibraryHeader.recents,
// id=YourLibraryHeader.search and id=YourLibraryHeader.plus; and under the row
// YourLibraryHeaderContentFiltersView {0, 110} 402x49.33, the chips. Recents is hidden on the account the tree
// is of; the header's model shows it where it says isRecentsAvailable, a clock between the spacer and Search
// (issue #21), and it goes to the trailing edge with the others. Spotify 9.2.10 can add its Download Center before
// Search (id=YourLibraryHeader.downloadCenter, 40pt wide where the others are 48pt); it keeps
// that place, so Search and the plus stay where they are without it. A folder (trees/continuous/1.txt:325-344)
// is the same header under YourLibrary_FolderImpl, with id=YourLibraryFolderHeader.back at the leading edge,
// its title, then contextMenu, plus and play or pause, and the chips at {0, 118}.
//
// The header neither moves nor shrinks as the list scrolls -- 03.txt, 05.txt and 06.txt hold it at
// {0, 0} 402x159.33 at three scroll positions -- so there is nothing here to follow: the row is laid out once a
// pass and stays where it is put.
//
// Each control moves by a transform rather than by a frame. Spotify's stack lays them out from constraints of
// its own on every pass, and Auto Layout sets a view's center and bounds and leaves its transform alone, so the
// move outlives the pass that made it (Search moves the Browse cells the same way). Nothing leaves the stack:
// an arranged view of Spotify's that hides traps its stack in updateConstraints (Kit/SGRRestyle.h), so what
// goes is alpha, touches and accessibility, and the title Spotify draws goes that way while ours is a subview
// of the header the stack does not arrange.
//
// A move is worked out from where the stack put the control, so it holds only until the stack puts it somewhere
// else, and the stack does that on passes of its own that reach neither the header nor the page: the header's
// model arriving after the page first laid out shows or hides a button, the title gets its text, the avatar
// its size. A button just shown stands where it stood hidden, at the row's leading edge (Recents in 03.txt),
// until the stack's next pass places it. Moves worked out on the page's pass alone were then off by however
// far each control went since -- over the title, off the screen -- until the page laid out again on the way
// back from a playlist (issue #21). So the row the controls stand in is watched too, and every pass of its own
// places them again.

#import "Core/SGCore.h"
#import "Core/SGSpotifyBuild.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Library.h"
#import "Redesigned/ContextMenu/SGRContextMenuRows.h"
#import "Redesigned/ContextMenu/ContextMenu.h"
#import "Redesigned/Search/Search.h"
#import "Redesigned/Theme/AppLook.h"

NSString *const SGRLibraryListIdentifier = @"YourLibraryContent.collectionView";

// From the header's trailing edge to the last control's 48pt box. The glass around the controls stops 2pt inside the box
// (kGroupPad), so it ends at the page's margin of 16, as Home's does.
static const CGFloat kRowInset = 14;
static char kTitleKey, kRowWatchedKey, kGroupGlassKey, kFolderGroupKey;
static char kRecentsKey, kSearchKey, kDownloadsKey, kPlusKey, kHeaderTitleKey;
static char kRoundGlassKey;
static char kBackKey, kMenuKey, kFolderPlusKey, kPlayKey, kPauseKey, kFolderTitleKey;
static char kChipsKey, kChipRowKey, kChipGlassKey;
static char kHeaderFadeKey;

static void vanish(UIView *view) {
    if (!view) return;
    if (view.alpha != 0) view.alpha = 0;
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static UIView *childNamed(UIView *host, NSString *marker) {
    for (UIView *sub in host.subviews) {
        if (SGClassNamed(sub.class, marker)) return sub;
    }
    return nil;
}

void SGRLibraryClearScrim(UIView *header) {
    if (!SGBelowiOS26()) {
        vanish(childNamed(header, @"GradientView"));
        return;
    }
    // The old scrim sometimes survived as an opaque black top band. Replace
    // it with a single transparent-to-black fade behind the toolbar controls.
    // With the list now running under the entire header, scrolling content is
    // visible at the lower end instead of a hard line above the chips.
    UIView *spotify = childNamed(header, @"GradientView");
    if (spotify) SGRConceal(spotify);
    UIView *fade = objc_getAssociatedObject(header, &kHeaderFadeKey);
    if (!fade) {
        fade = [UIView new];
        fade.userInteractionEnabled = NO;
        fade.accessibilityElementsHidden = YES;
        fade.backgroundColor = UIColor.clearColor;
        CAGradientLayer *gradient = [CAGradientLayer layer];
        // The title starts around y=62 in Spotify's header and the chips
        // start around y=110.
        // Keep the top dark through
        // the beginning of the title, then dissolve across its lower half.
        // The fade's frame is still clipped at the REAL chip-row origin.
        // Reduce the heavy black cap, but let the softer darkening last
        // farther through the title. Opacity still reaches zero at the
        // actual top of the filter chips (fade.frame's bottom boundary).
        gradient.colors = @[(id)[UIColor colorWithWhite:0 alpha:0.90].CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:0.86].CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:0.65].CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:0.28].CGColor,
                            (id)[UIColor colorWithWhite:0 alpha:0].CGColor];
        gradient.locations = @[@0, @0.53, @0.75, @0.93, @1];
        gradient.startPoint = CGPointMake(0.5, 0);
        gradient.endPoint = CGPointMake(0.5, 1);
        [fade.layer addSublayer:gradient];
        objc_setAssociatedObject(header, &kHeaderFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Only the navigation title/control row has a fade. The filters start
    // below it (at y=95 in the current library tree) and must have *no*
    // backdrop, including none from our own gradient.
    UIView *filters = childNamed(header, @"YourLibraryHeaderContentFiltersView");
    CGFloat endY = filters ? CGRectGetMinY(filters.frame) : MIN(95, header.bounds.size.height);
    endY = MIN(MAX(endY, 0), header.bounds.size.height);
    fade.frame = CGRectMake(0, 0, header.bounds.size.width, endY);
    CAGradientLayer *gradient = (CAGradientLayer *)fade.layer.sublayers.firstObject;
    gradient.frame = fade.bounds;
    if (fade.superview != header) [header insertSubview:fade atIndex:0];
    else if (header.subviews.firstObject != fade) [header sendSubviewToBack:fade];
}

#pragma mark - the controls

// The header's controls, in the order they are to read from the leading edge, leaving out what this build does
// not have, what Spotify has hidden (a folder shows play or pause, never both) and what has not been laid out.
static NSMutableArray<UIView *> *controlsIn(UIView *header, NSArray<NSString *> *identifiers, const void *const keys[], BOOL keepOpenGroup) {
    UIView *controls[identifiers.count];
    SGRFindByIdentifiers(header, identifiers, keys, controls);
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    for (NSUInteger i = 0; i < identifiers.count; i++) {
        UIView *control = controls[i];
        // A Library menu's temporarily transparent controls still occupy their
        // normal slots; do not reflow the title or the closing morph's target.
        BOOL menuControl = keepOpenGroup && SGRGlassGroupMenuOpen(control);
        if (control && !control.hidden && (control.alpha > 0.01 || menuControl) && control.bounds.size.width > 1)
            [found addObject:control];
    }
    return found;
}

// Puts the controls at the header's trailing edge, the last of them flush against it and each keeping the width
// it has, and answers where the leading edge of the first of them fell. Right to left that edge is the left one, and the
// controls stand in the opposite order.
static CGFloat placeTrailing(UIView *header, NSArray<UIView *> *controls) {
    BOOL rtl = SGRRightToLeft(header);
    CGFloat right = rtl ? kRowInset + SGRSideInsets(header).left : header.bounds.size.width - kRowInset - SGRSideInsets(header).right;
    for (UIView *control in controls.reverseObjectEnumerator) {
        CGFloat width = control.bounds.size.width;
        // The center is where Auto Layout put the control, whatever transform is on it; its frame is not.
        CGFloat natural = [control.superview convertPoint:CGPointZero toView:header].x + control.center.x - width / 2;
        CGAffineTransform move = CGAffineTransformMakeTranslation((rtl ? right : right - width) - natural, 0);
        if (!CGAffineTransformEqualToTransform(control.transform, move)) control.transform = move;
        right += rtl ? width : -width;
    }
    return right;
}

// `place` again after every pass of the row the controls stand in (see the top of the file), for as long as it
// is in the header. The row is the stack's container, a plain UIView the Kit can watch; what `place` does not
// touch -- the header's height, the list under it -- stays the page's pass's.
static void watchRow(UIView *row, UIView *header, NSArray<UIView *> *(*place)(UIView *header)) {
    if (!row || objc_getAssociatedObject(row, &kRowWatchedKey)) return;
    objc_setAssociatedObject(row, &kRowWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakHeader = header;
    SGRObserveLayout(row, ^(UIView *view) {
        UIView *owner = weakHeader;
        if (!owner || ![view isDescendantOfView:owner]) return;
        // Once, the first time the row's pass finds a control away from where the page's pass left it.
        static BOOL logged;
        NSMutableArray<NSNumber *> *before = logged ? nil : [NSMutableArray array];
        for (UIView *sub in before ? view.subviews : @[]) [before addObject:@(sub.transform.tx)];
        NSArray<UIView *> *placed = place(owner);
        if (!before || !owner.window) return;
        for (NSUInteger i = 0; i < before.count && i < view.subviews.count; i++) {
            if (fabs(view.subviews[i].transform.tx - before[i].doubleValue) < 0.5) continue;
            logged = YES;
            SGLog(@"redesign library: the header's row laid out on its own after the page, its %lu controls placed again",
                  (unsigned long)placed.count);
            break;
        }
    });
}

#pragma mark - the title

static NSString *textIn(UIView *label) {
    __block NSString *text = nil;
    SGFirstView(label, ^BOOL(UIView *view) {
        if ([view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length) text = ((UILabel *)view).text;
        return text != nil;
    });
    return text;
}

static UILabel *titleIn(UIView *header) {
    UILabel *title = objc_getAssociatedObject(header, &kTitleKey);
    if (!title) {
        title = [UILabel new];
        title.textColor = SGRPrimary();
        title.accessibilityTraits = UIAccessibilityTraitHeader;
        title.adjustsFontSizeToFitWidth = YES;
        title.minimumScaleFactor = 0.6;
        title.userInteractionEnabled = NO;
        objc_setAssociatedObject(header, &kTitleKey, title, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (title.superview != header) [header addSubview:title];
    return title;
}

// The title Spotify's own says, so it follows the app's language, in the Music app's size on the row's middle. `leading` is
// where it starts and `trailing` the edge of the first control, which are right and left of it right to left.
static void layoutTitle(UIView *header, UIView *spotifyTitle, CGFloat leading, CGFloat trailing, CGFloat middle) {
    UILabel *title = titleIn(header);
    NSString *text = textIn(spotifyTitle);
    if (text.length && ![title.text isEqualToString:text]) {
        title.text = text;
        title.accessibilityLabel = text;
    }
    UIFont *font = SGRFont(UIFontTextStyleLargeTitle, UIFontWeightBold, UIContentSizeCategoryLarge);
    if (![title.font isEqual:font]) title.font = font;

    CGFloat height = ceil(font.lineHeight);
    BOOL rtl = SGRRightToLeft(header);
    CGFloat left = rtl ? trailing + SGRGrid : leading, right = rtl ? leading : trailing - SGRGrid;
    CGRect frame = CGRectMake(left, round(middle - height / 2), MAX(0, right - left), height);
    if (!CGRectEqualToRect(title.frame, frame)) title.frame = frame;
}

static CGFloat titleStart(UIView *header) {
    CGFloat start = SGRContentStart(header);
    return SGRRightToLeft(header) ? header.bounds.size.width - start : start;
}

#pragma mark - the two headers

static BOOL isFace(UIView *view) {
    return SGRIsAvatar(view);
}

// The root header's controls at its trailing edge, the avatar last, and the title before them. Answers what it
// placed in the order it reads, nothing while the header has no control laid out.
// How far a group's capsule reaches past its first and last control: the 48pt buttons hold their glyphs well inside.
static const CGFloat kGroupPad = -2;

static NSArray<UIView *> *placeRoot(UIView *header) {
    UIView *spotifyTitle = SGRFindByIdentifier(header, @"YourLibraryHeader.title", &kHeaderTitleKey);
    UIView *plus = SGRFindByIdentifier(header, @"YourLibraryHeader.plus", &kPlusKey);
    SGRWatchLibraryCreateMenu(plus);
    if (SGBelowiOS26()) SGRWatchLegacyLibraryCreateDropdown(plus);
    vanish(spotifyTitle);
    static const void *keys[] = {&kRecentsKey, &kDownloadsKey, &kSearchKey, &kPlusKey};
    NSMutableArray<UIView *> *trailing = controlsIn(header, @[
        @"YourLibraryHeader.recents", @"YourLibraryHeader.downloadCenter", @"YourLibraryHeader.search",
        @"YourLibraryHeader.plus",
    ], keys, SGBelowiOS26());
    UIView *face = SGFirstView(header, ^BOOL(UIView *view) {
        return isFace(view) && view.bounds.size.width > 1;
    });
    if (face) [trailing addObject:face];
    if (!trailing.count) return trailing;

    CGFloat leading = placeTrailing(header, trailing);
    UIView *host = trailing.firstObject.superview;
    BOOL shared = YES;
    for (UIView *control in trailing) shared = shared && control.superview == host;
    BOOL grouped = shared && trailing.count > 1;
    UIView *pane = SGRGlassGroupPill(host, grouped ? trailing : @[], &kGroupGlassKey, 44, kGroupPad, kGroupPad);
    if (pane && SGUseLegacyGlass()) SGRUnclipUpTo(pane.superview, ^BOOL(UIView *v) { return v == header; });
    for (UIView *control in trailing) {
        UIView *round = objc_getAssociatedObject(control, &kRoundGlassKey);
        if (pane) round.hidden = YES;
        else if (SGBelowiOS26()) SGRGlassInside(control, &kRoundGlassKey, 44);
    }

    CGRect row = SGFrameIn(trailing.firstObject, header);
    layoutTitle(header, spotifyTitle, titleStart(header), leading, CGRectGetMidY(row));
    for (UIView *control in trailing) watchRow(control.superview, header, placeRoot);
    SGRLookDressHeader(header);
    return trailing;
}

// The folder header's controls at its trailing edge and the title between them and the back button, which stays
// where Spotify has it. Answers what it placed in the order it reads, the back button first.
static NSArray<UIView *> *placeFolder(UIView *header) {
    UIView *spotifyTitle = SGRFindByIdentifier(header, @"YourLibraryFolderHeader.title", &kFolderTitleKey);
    vanish(spotifyTitle);
    UIView *back = SGRFindByIdentifier(header, @"YourLibraryFolderHeader.back", &kBackKey);
    static const void *keys[] = {&kMenuKey, &kFolderPlusKey, &kPlayKey, &kPauseKey};
    NSMutableArray<UIView *> *placed = controlsIn(header, @[
        @"YourLibraryFolderHeader.contextMenu", @"YourLibraryFolderHeader.plus",
        @"YourLibraryFolderHeader.play", @"YourLibraryFolderHeader.pause",
    ], keys, NO);
    if (!placed.count && !back) return placed;

    BOOL rtl = SGRRightToLeft(header);
    CGFloat trailingEdge = placed.count ? placeTrailing(header, placed)
        : rtl ? kRowInset + SGRSideInsets(header).left : header.bounds.size.width - kRowInset - SGRSideInsets(header).right;
    if (SGBelowiOS26() && back.bounds.size.width >= 1) SGRGlassInside(back, &kRoundGlassKey, 44);
    UIView *more = SGRFindByIdentifier(header, @"YourLibraryFolderHeader.contextMenu", &kMenuKey);
    UIView *plus = SGRFindByIdentifier(header, @"YourLibraryFolderHeader.plus", &kFolderPlusKey);
    NSMutableArray<UIView *> *pair = [NSMutableArray array];
    for (UIView *control in placed) {
        if ((control == more || control == plus) && !control.hidden && control.bounds.size.width >= 1)
            [pair addObject:control];
    }
    UIView *host = more.superview ?: plus.superview;
    BOOL grouped = pair.count > 1 && more.superview == plus.superview;
    UIView *pane = SGRGlassGroupPill(host, grouped ? pair : @[], &kFolderGroupKey, 44, kGroupPad, kGroupPad);
    for (UIView *control in pair) {
        UIView *round = objc_getAssociatedObject(control, &kRoundGlassKey);
        if (pane) round.hidden = YES;
        else if (SGBelowiOS26()) SGRGlassInside(control, &kRoundGlassKey, 44);
    }

    if (back) [placed insertObject:back atIndex:0];
    CGRect rowFrame = SGFrameIn(placed.firstObject, header);
    CGFloat leading = !back ? titleStart(header) : rtl ? CGRectGetMinX(rowFrame) - SGRGrid : CGRectGetMaxX(rowFrame) + SGRGrid;
    layoutTitle(header, spotifyTitle, leading, trailingEdge, CGRectGetMidY(rowFrame));
    for (UIView *control in placed) watchRow(control.superview, header, placeFolder);
    return placed;
}

// The plain view FilterChipView draws its capsule fill with, under the label and the border: the first
// subview that is neither our glass nor one of Spotify's classes.
static UIView *chipFill(UIView *chip, UIView *glass) {
    for (UIView *sub in chip.subviews) {
        if (sub != glass && [sub isMemberOfClass:UIView.class]) return sub;
    }
    return nil;
}

// A selected chip is painted a solid colour of its own to say so (made a tint over the glass by SGRRepaint.x, so
// translucent but never the neutral white); an unselected one a translucent white that SGRRepaint.x now keeps from
// ever landing.
static BOOL chipIsSelected(UIView *fill) {
    CGColorRef color = fill.layer.backgroundColor;
    return color && CGColorGetAlpha(color) > 0.3;
}

// A chip grows and stretches under a finger below iOS 26 (SGGlassInteractive, with the legacy glass), and the
// views it stands in clip to their bounds: the cell, the stacks and the chips' collection, which is as tight as
// the chips themselves. They cut the grown capsule off at its edges. Every view from the chip up to the chips'
// row stops clipping; the row is as wide as the screen, so nothing shows that was not on screen already. The
// search results' chips (Search/SearchHeader.x) are the same views in a row of their own, and are taken the same way.
static BOOL inLibraryChips(UIView *view);
// The cross at the leading end of the chips while a filter is picked (Clear filters, a ClearChipView): a round chip
// of its own, a grey fill with the icon in it.
static BOOL isClearChip(UIView *view) {
    return SGClassEndsWith(view.class, @"ClearChipView");
}

static void unclipChip(UIView *chip) {
    if (!SGUseLegacyGlass() || !inLibraryChips(chip)) return;
    SGRUnclipUpTo(chip.superview, ^BOOL(UIView *v) {
        Class cls = v.class;
        return SGClassEndsWith(cls, @"YourLibraryHeaderContentFiltersView") || SGClassNamed(cls, @"AssistedCurationFiltersElement")
            || [v.accessibilityIdentifier isEqualToString:SGRSearchFiltersIdentifier];
    });
}

// The glass goes in the chip itself, first among its subviews and under the fill, the way every round
// control of the header gets its own: a selected chip's solid colour then covers it by order, with no pass
// needed to take it away, and an unselected one's fill is clear, so what is seen through it is glass.
// (Glass inside the fill was above the fill's own paint, so the grey Spotify painted back showed through
// it, and a selected chip had the glass laid over its colour.)
static void glassChip(UIView *chip) {
    unclipChip(chip);
    UIView *fill = chipFill(chip, objc_getAssociatedObject(chip, &kChipGlassKey));
    SGRGlassChip(chip, fill, fill && !isClearChip(chip) && chipIsSelected(fill), &kChipGlassKey);
}

// Picking a filter makes the chips' collection lay them out again at new widths (the selected one grows, the
// others move or are reused), which reaches neither the header nor the page, so the glass kept the width it was
// given on the last page pass: a capsule too narrow or too wide for its chip, cut by the cell's clip, until the
// next tap laid the page out again. The chip is watched for its own layout and its glass is sized again on every
// pass of it (the legacy glass builds its mesh for a size, so autoresizing alone would not follow).
static void watchChip(UIView *chip) {
    SGRWatchLayout(chip, ^(UIView *view) { glassChip(view); });
}

// Playlists / Podcasts / Albums / Artists: each chip is Components.UI.FilterChips' own FilterChipView, a flat
// capsule unselected, unlike every other capsule the redesign gives a row of controls. Walked rather than
// hooked -- the class is a Swift one with no mangled name in the tree to hook by. The fill's repaint is
// held clear by SGRRepaint.x's hook, so this pass only has to make sure the glass is there.
static void glassChips(UIView *header) {
    UIView *chips = SGRFindByIdentifier(header, @"Components.UI.FilterChips", &kChipsKey);
    if (!chips) return;
    SGForEachView(chips, ^(UIView *v) {
        if (!SGClassIs(v.class, @"EncoreConsumerMobile_BaseKit.FilterChipView") && !isClearChip(v)) return;
        glassChip(v);
        watchChip(v);
    });
}

static BOOL isChipView(UIView *view) {
    return SGClassIs(view.class, @"EncoreConsumerMobile_BaseKit.FilterChipView");
}

// Only the chips of a library header or a folder's, the search results' and the Find page's of the Add songs sheet
// (Songs / Artists / Albums: the same chips in an AssistedCurationFiltersElement), the rows of these chips
// that are glass: Home has chips of its own, with their own treatment.
static BOOL inLibraryChips(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        if (SGClassEndsWith(v.class, @"YourLibraryHeaderContentFiltersView")) return YES;
        if ([v.accessibilityIdentifier isEqualToString:SGRSearchFiltersIdentifier]) return YES;
        if (SGClassNamed(v.class, @"AssistedCurationFiltersElement")) return YES;
    }
    return NO;
}

// Asked on every paint of a chip's fill, so the answer is kept on the chip (a reused cell's chip stays in its row).
BOOL SGRIsGlassChip(UIView *chip) {
    static char kGlassChipKey;
    if (!chip) return NO;
    NSNumber *known = objc_getAssociatedObject(chip, &kGlassChipKey);
    if (known) return known.boolValue;
    if (!chip.window) return NO;
    BOOL glass = inLibraryChips(chip);
    objc_setAssociatedObject(chip, &kGlassChipKey, @(glass), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return glass;
}

// A chip's fill was painted (SGRRepaint.x): selecting a chip or letting it go repaints the fill and lays
// nothing out, so the glass stayed as the last layout left it. Deselected, the Playlists chip kept its glass
// hidden from the selected state and at the width of a chip that had been another one in the reused cell,
// and had no pill at all until the page happened to lay out.
void SGRLibraryChipPainted(UIView *chip) {
    if (!chip.window || !(isChipView(chip) || isClearChip(chip)) || !inLibraryChips(chip)) return;
    glassChip(chip);
    watchChip(chip);
}

// The chips' own collection lays out when a filter is picked or cleared: the cells are reloaded, a chip comes
// back in a cell that was another chip's or a new one, and the header's page, which glassChips walks from,
// is not laid out at all. Each pass of that collection takes every chip in it through the same two steps.
%group LegacyChips
%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    UIView *collection = (UIView *)self;
    if (![collection.accessibilityIdentifier isEqualToString:@"Layout.CollectionView"] || !inLibraryChips(collection)) return;
    SGForEachView(collection, ^(UIView *v) {
        if (isChipView(v) || isClearChip(v)) { glassChip(v); watchChip(v); }
    });
}
%end
%end

#pragma mark - no backing

// Spotify backs the whole header, chips row included, with an opaque surface, and lays the list out below
// it, so the chips' glass had nothing but black behind it. The header's own paint goes (SGRRepaint.x holds it
// clear) and nothing stands in its place: the title row, the buttons and the chips float over the page. A plate
// of ours behind the title row stood at the size of the last layout pass and cut off any animation of the header,
// and the page behind it is black already. The list is stretched up under the chips row with an inset of the same
// height, so its first row still starts below the chips and the rest scroll under the glass. The chips row is
// YourLibraryHeaderContentFiltersView {0, 95} 390x52 of the 390x147 header.
static void clearBacking(UIView *header) {
    if (header.layer.backgroundColor) header.layer.backgroundColor = NULL;
    if (header.opaque) header.opaque = NO;
    // The title row contains two full-width wrapper views flagged opaque in
    // the current Spotify tree. Even without a background color, they can
    // flatten the fade over the scrolling library into a black rectangle.
    for (UIView *sub in header.subviews) {
        if (![sub isMemberOfClass:UIView.class] || sub.bounds.size.width < header.bounds.size.width - 2) continue;
        for (UIView *v in @[sub, sub.subviews.firstObject ?: sub]) {
            if (![v isMemberOfClass:UIView.class]) continue;
            if (v.bounds.size.height > 0 && v.bounds.size.height <= 55) {
                v.backgroundColor = UIColor.clearColor;
                v.layer.backgroundColor = NULL;
                v.opaque = NO;
                v.layer.opaque = NO;
            }
        }
    }
}

// The previous attempt removed the black header paint but left the entire
// collection *below* the 147pt header. A transparent fade then showed only
// the window's black canvas, looking like a solid bar. Put the collection
// behind the header while preserving Recents' original screen position:
// compensate the moved viewport with the same amount of content inset and
// content offset. Do not move the sort row independently of its list.
static char kUnderHeaderKey, kListKey, kReserveKey, kWrittenInsetKey, kWrittenIndicatorKey;

// The header and collection can lay out independently. Read the actual bottom of
// the header in page coordinates, not the height captured on the first page pass.
static CGFloat libraryHeaderReserve(UIView *page, UIView *header, CGFloat fallback) {
    CGFloat reserve = 0;
    UIView *filters = childNamed(header, @"YourLibraryHeaderContentFiltersView");
    if (filters && filters.bounds.size.height > 1) {
        CGFloat bottom = CGRectGetMaxY([filters convertRect:filters.bounds toView:page]);
        if (bottom > 1 && bottom < 260) reserve = bottom;
    }
    if (header.bounds.size.height > 1) {
        CGFloat bottom = CGRectGetMaxY([header convertRect:header.bounds toView:page]);
        if (bottom > 1 && bottom < 260) reserve = MAX(reserve, bottom);
    }
    return reserve > 1 ? reserve : fallback;
}

static void reconcileLibraryHeaderInset(UIScrollView *list, CGFloat reserve) {
    if (reserve < 1 || reserve >= 260) return;
    NSNumber *saved = objc_getAssociatedObject(list, &kReserveKey);
    NSNumber *written = objc_getAssociatedObject(list, &kWrittenInsetKey);
    UIEdgeInsets inset = list.contentInset;
    CGFloat adjustedTop = list.adjustedContentInset.top;
    CGFloat minimumTop = MAX(0, reserve - (adjustedTop - inset.top));
    BOOL ownsInset = written && saved && fabs(inset.top - written.doubleValue) <= 0.5;
    BOOL atRest = !list.isDragging && !list.isDecelerating &&
        list.contentOffset.y <= -adjustedTop + 1.5;

    // Spotify may write an absolute top inset again after our page pass. In
    // that case restore the missing space, not another full header height.
    CGFloat target = MAX(inset.top, minimumTop);
    if (ownsInset && atRest)
        target = MAX(minimumTop, inset.top + reserve - saved.doubleValue);
    if (fabs(target - inset.top) > 0.5) {
        inset.top = target;
        objc_setAssociatedObject(list, &kReserveKey, @(reserve), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list, &kWrittenInsetKey, @(target), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView performWithoutAnimation:^{
            list.contentInset = inset;
            if (atRest) list.contentOffset = CGPointMake(list.contentOffset.x, -list.adjustedContentInset.top);
        }];
    } else if (!ownsInset || atRest) {
        objc_setAssociatedObject(list, &kReserveKey, @(reserve), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list, &kWrittenInsetKey, @(inset.top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIEdgeInsets indicators = list.verticalScrollIndicatorInsets;
    NSNumber *writtenIndicator = objc_getAssociatedObject(list, &kWrittenIndicatorKey);
    if (!writtenIndicator || fabs(indicators.top - writtenIndicator.doubleValue) > 0.5 || indicators.top < reserve) {
        indicators.top = MAX(indicators.top, reserve);
        objc_setAssociatedObject(list, &kWrittenIndicatorKey, @(indicators.top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!UIEdgeInsetsEqualToEdgeInsets(indicators, list.verticalScrollIndicatorInsets))
            list.verticalScrollIndicatorInsets = indicators;
    }
}

static void showListBehindHeader(UIView *page, UIView *header) {
    UIView *content = childNamed(page, @"YourLibraryContentView");
    if (!content || !SGClassEndsWith(content.class, @"YourLibraryContentView")) return;
    UIView *candidate = SGRFindByIdentifier(content, SGRLibraryListIdentifier, &kListKey);
    if (![candidate isKindOfClass:UIScrollView.class]) return;
    UIScrollView *list = (UIScrollView *)candidate;
    NSNumber *raised = objc_getAssociatedObject(list, &kUnderHeaderKey);
    CGFloat shift = content.frame.origin.y;
    if (shift < -0.5 || shift > 200) return;
    CGFloat reserve = libraryHeaderReserve(page, header, raised ? raised.doubleValue : shift);
    if (reserve < 1 || reserve >= 260) return;

    if (!raised) objc_setAssociatedObject(list, &kUnderHeaderKey, @(shift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (shift > 0.5) {
        CGRect frame = content.frame;
        frame.origin.y = 0;
        frame.size.height += shift;
        content.frame = frame;
    }
    if (list.frame.size.height < content.bounds.size.height - 1) {
        CGRect frame = list.frame;
        frame.size.height = content.bounds.size.height;
        list.frame = frame;
    }
    reconcileLibraryHeaderInset(list, reserve);

    // A later layout of either view need not reach layoutRoot/layoutFolder.
    // Reconcile just the inset there; never resize the viewport from a child pass.
    __weak UIView *weakPage = page;
    __weak UIView *weakHeader = header;
    __weak UIView *weakContent = content;
    __weak UIScrollView *weakList = list;
    void (^reconcile)(UIView *) = ^(UIView *view) {
        UIView *p = weakPage, *h = weakHeader, *c = weakContent;
        UIScrollView *l = weakList;
        if (!p || !h || !c || !l || !p.window ||
            ![h isDescendantOfView:p] || ![l isDescendantOfView:c] ||
            c.superview != p || fabs(c.frame.origin.y) > 0.5) return;
        CGFloat currentReserve = libraryHeaderReserve(p, h, 0);
        reconcileLibraryHeaderInset(l, currentReserve);
    };
    if (!SGRObservesLayout(list)) SGRWatchLayout(list, reconcile);
    if (!SGRObservesLayout(header)) SGRWatchLayout(header, reconcile);
}

// Spotify reserves its old full-width tab-bar gutter at the bottom of the
// library page even though Vitrine floats separate circles and mini-player
// above the content. The content/list stop 52pt early on a 402x874 device
// (822pt vs. 874pt); the uncovered region is the black "chin". Extend only
// the library's scroll viewport into that existing gap, not the chrome or
// the page's safe area, and leave Spotify's adjusted insets unchanged.
static void showListUnderFloatingBar(UIView *page) {
    UIView *content = childNamed(page, @"YourLibraryContentView");
    if (!content || !SGClassEndsWith(content.class, @"YourLibraryContentView")) return;
    UIScrollView *list = (UIScrollView *)SGRFindByIdentifier(content, SGRLibraryListIdentifier, &kListKey);
    if (![list isKindOfClass:UIScrollView.class]) return;

    CGFloat gap = CGRectGetHeight(page.bounds) - CGRectGetMaxY(content.frame);
    // Only the reserved bottom bar gap, never force an arbitrary full-screen
    // list if Spotify is showing a short sheet or a transition-sized page.
    if (gap <= 0.5 || gap > 100 || content.frame.origin.y > 0.5) return;
    CGRect frame = content.frame;
    frame.size.height += gap;
    if (!CGRectEqualToRect(content.frame, frame)) content.frame = frame;
    CGRect listFrame = list.frame;
    if (CGRectGetMaxY(listFrame) < CGRectGetHeight(content.bounds) - 0.5) {
        listFrame.size.height += CGRectGetHeight(content.bounds) - CGRectGetMaxY(listFrame);
        if (!CGRectEqualToRect(list.frame, listFrame)) list.frame = listFrame;
    }
}

// Spotify's filter wrappers are marked opaque even with a nil background:
// on an overlaid scroller that opaque promise can render as a black sheet.
// Clear only the wrappers, never the actual chips or their glass capsules.
static void clearFilterStripe(UIView *header) {
    UIView *filters = childNamed(header, @"YourLibraryHeaderContentFiltersView");
    if (!filters) return;
    UIView *wrapper = filters.subviews.firstObject;
    for (UIView *v in @[filters, wrapper ?: filters]) {
        if (v == nil) continue;
        if (v.backgroundColor != UIColor.clearColor) v.backgroundColor = UIColor.clearColor;
        if (v.layer.backgroundColor) v.layer.backgroundColor = NULL;
        if (v.opaque) v.opaque = NO;
        if (v.layer.opaque) v.layer.opaque = NO;
    }
}

static void layoutRoot(UIView *page) {
    UIView *header = childNamed(page, @"YourLibraryHeaderView");
    if (!header && SGSpotifyUses92Architecture()) {
        static char kModernHeaderKey;
        static Class cls;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ cls = SGRSwiftClass(@"YourLibrary_YourLibraryXImpl", @"YourLibraryHeaderView"); });
        if (cls) header = SGFindRemembered(page, &kModernHeaderKey, ^BOOL(UIView *view) {
            return [view isKindOfClass:cls];
        });
    }
    if (!header) return;
    [header layoutIfNeeded];
    SGRLibraryWash(page, header);
    SGRLibraryClearScrim(header);
    if (SGRAppTurns() && !SGSpotifyUses92Architecture()) {
        // 9.1.x starts its chips at the screen's edge, on its side under the notch (seen on 9.1.90, 2026-12-22).
        UIScrollView *row = (UIScrollView *)SGRFindByIdentifier(header, @"Layout.CollectionView", &kChipRowKey);
        row.contentInsetAdjustmentBehavior = SGRSideways(header) ? UIScrollViewContentInsetAdjustmentAlways : UIScrollViewContentInsetAdjustmentNever;
    }
    if (SGBelowiOS26()) {
        glassChips(header);
        UIView *filters = childNamed(header, @"YourLibraryHeaderContentFiltersView");
        if (filters && header.bounds.size.height > 1) {
            clearBacking(header);
            clearFilterStripe(header);
            showListBehindHeader(page, header);
        }
        showListUnderFloatingBar(page);
    }

    NSArray<UIView *> *trailing = placeRoot(header);
    if (!trailing.count) return;

    // The first pass that laid the header out, not the first pass at all: a page appearing lays out before
    // its controls have a size, and a line off that pass would say the header was left as Spotify's.
    UIView *face = isFace(trailing.lastObject) ? trailing.lastObject : nil;
    static BOOL logged;
    if (!logged && header.window && face) {
        logged = YES;
        SGLog(@"redesign library: header %@, %lu controls at the trailing edge, avatar %@, chips %@",
              NSStringFromCGRect(header.frame), (unsigned long)trailing.count, face ? @"found" : @"not found",
              childNamed(header, @"YourLibraryHeaderContentFiltersView") ? @"Spotify's" : @"not found");
    }
}

static void layoutFolder(UIView *page) {
    UIView *header = childNamed(page, @"FolderHeaderView");
    if (!header) return;
    [header layoutIfNeeded];
    SGRLibraryClearScrim(header);
    if (SGBelowiOS26()) {
        glassChips(header);
        UIView *filters = childNamed(header, @"YourLibraryHeaderContentFiltersView");
        if (filters && header.bounds.size.height > 1) {
            clearBacking(header);
            clearFilterStripe(header);
            showListBehindHeader(page, header);
        }
        showListUnderFloatingBar(page);
    }

    NSArray<UIView *> *placed = placeFolder(header);
    if (!placed.count) return;

    UIView *back = SGRFindByIdentifier(header, @"YourLibraryFolderHeader.back", &kBackKey);
    NSUInteger trailing = placed.count - (back ? 1 : 0);
    static BOOL logged;
    if (!logged && header.window && trailing) {
        logged = YES;
        SGLog(@"redesign library: folder header %@, back %@, %lu controls at the trailing edge, chips %@",
              NSStringFromCGRect(header.frame), back ? @"found" : @"not found", (unsigned long)trailing,
              childNamed(header, @"YourLibraryHeaderContentFiltersView") ? @"Spotify's" : @"not found");
    }
}

%hook _TtC28YourLibrary_YourLibraryXImpl15YourLibraryView
- (void)layoutSubviews {
    %orig;
    layoutRoot((UIView *)self);
}

- (void)safeAreaInsetsDidChange {
    %orig;
    SGRLayOutAgain((UIView *)self);
}
%end

%hook _TtC22YourLibrary_FolderImpl10FolderView
- (void)layoutSubviews {
    %orig;
    layoutFolder((UIView *)self);
}

- (void)safeAreaInsetsDidChange {
    %orig;
    SGRLayOutAgain((UIView *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGBelowiOS26()) { %init(LegacyChips); }
    SGRequireClasses(@[
        @"_TtC28YourLibrary_YourLibraryXImpl15YourLibraryView",
        @"_TtC22YourLibrary_FolderImpl10FolderView",
        @"_TtC21YourLibrary_CommonKit35YourLibraryHeaderContentFiltersView",
        @"_TtC29ListeningActivity_ElementsKit21AdaptiveFaceContainer",
    ]);
}
