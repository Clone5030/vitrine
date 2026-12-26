// Playlist redesign: Select, Sort and Mix on the playlist's ⋯ sheet, where the rest of Spotify's curation row
// already is.
//
// Spotify puts seven pills over the first track -- Add, Mix, Notes, Video, Edit, Sort, Name & details
// (own-playlist/01.txt:33) -- and the Music app has none of them: its playlist sorts from its own ⋯ menu.
// So PlaylistRows.x closes the row up (unless Glass playlist chips is on) and these two rows stand in its place,
// because Sort and Mix are the only two of the seven the ⋯ menu does not already offer.
//
// Spotify 9.2.10 adds Select to the pills, to pick several songs, and nothing for it to the ⋯ menu: it is the first row,
// where the pills are closed up. Picked again it ends the mode, and it is checked while that is on: Spotify's ✕ comes
// only with the first song picked.
//
// **Why these are rows of the mod's own and not rows of Spotify's menu.** The sheet is
// ContextMenu_InternalImpl.ContextMenuViewController, a table whose rows come from Swift item factories
// with no ObjC surface: nothing can be read out of them and nothing can be put between them. What can be
// set is the table's header or footer view, which is how Speed and pitch has ridden on the player's menu
// since it shipped (Shared/Player/SpeedPitchMenu.x). So the block goes in the header, above Spotify's own
// rows, and is laid out by hand at the table's width.
//
// **And why not a menu of the redesign's own instead.** Building the sheet would mean owning its contents:
// every row Spotify offers for a playlist, which varies by whose playlist it is, by market, by account and
// by flag, each in the app's language and each doing something only Spotify's own code knows how to do.
// None of that can be read off the item factories, so it would have to be a hard-coded list in one
// language that goes stale the day Spotify adds a row -- the same trap the album's footer and the artist's
// sections are written to avoid. Spotify keeps its rows; the mod adds to them.
//
// Which sheet is the playlist's: the ⋯ that opened it is the redesign's own pinned button
// (Kit/SGRActionRow.h), so it records its page as it is tapped and a sheet that appears within
// SGRPinnedMoreWindow of that belongs to it. Under the native look nothing pins a ⋯ and nothing here runs.
//
// What each row does is fire Spotify's own pill, so the action, the sheet Sort opens and the state Mix
// keeps are all Spotify's; the words are read off the pills for the same reason. The pills sit in a list
// cell closed up to nothing, which the page hands over as it lays out (SGRPlaylistTakeCuration) and which
// is held from the page, so they are still there to fire once the list has scrolled past them.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"
#import "Redesigned/ContextMenu/ContextMenu.h"

NSString *const SGRPlaylistCurationIdentifier = @"PlaylistCuration.Row.CurationActionsToolbar";

// Mix says what it is in its identifier; Sort is an Encore.Button.Primary like Video, Edit and Name &
// details, and its only word is the word in the app's language, so it is told apart by the glyph it draws
// (SpotifyShared has `sort`, `sortDown`, `sortUp` and `arrowUpDown`, and Encore's icon knows its own name).
static NSString *const kMixIdentifier = @"ListPlatform.ToolbarActions.MixButton";
// The capsule Mix is drawn as, for a row whose Mix comes without that identifier.
static NSString *const kMixClass = @"MixingDecoratedCapsuleButtonView";

// The sheet's own measures and type: this draws on Spotify's sheet, not on a page of the redesign's, so it
// takes the sheet's side margin and row height rather than the Kit's tokens, as Speed and pitch does.
static const CGFloat kLeastRowHeight = 56, kTextMargin = 12, kSideMargin = 16, kGlyphSide = 24, kGlyphGap = 16;

static NSString *const kSelectIdentifier = @"PlaylistCuration.SelectButton";

static char kToolbarKey, kSortKey, kBlockKey, kDecidedKey, kSelectKey;

#pragma mark - Spotify's pills

// The row has the identifier on 9.1.90. On 9.2.10 it is another view, with none (simulator trees, 2026-12-22).
static BOOL isCuration(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:SGRPlaylistCurationIdentifier]
        || SGClassNamed(view.class, @"DefaultToolbarElementUI");
}

UIView *SGRPlaylistCurationIn(UIView *cell) {
    return SGFindRemembered(SGCellContent(cell), &kToolbarKey, ^BOOL(UIView *v) { return isCuration(v); });
}

// The SPTEncoreIcon an Encore icon view was built with, which knows its own name. Encore keeps it in a
// Swift ivar with no getter, as Redesigned/Navbar/TabBar.x found -- but not always the same one: the view
// holds both `icon` and `experimentalIcon` (nm on SpotifyShared), and reading `icon` alone left the Sort
// pill unrecognized on the phone while Mix, which is known by its identifier, came through
// (device 2026-09-20). So every object ivar the view has is asked, and the first that knows a name answers.
static NSString *glyphName(UIView *iconView) {
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(iconView.class, &count);
    NSString *found = nil;
    for (unsigned int i = 0; i < count && !found; i++) {
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (!type || type[0] != '@') continue;
        id value = object_getIvar(iconView, ivars[i]);
        if (![value respondsToSelector:@selector(name)]) continue;
        NSString *name = [value name];
        if ([name isKindOfClass:NSString.class] && name.length) found = name;
    }
    free(ivars);
    return found;
}

static NSString *pillGlyph(UIView *pill) {
    static Class iconClass;
    if (!iconClass) iconClass = NSClassFromString(@"SPTEncoreIconView");
    __block NSString *name = nil;
    SGFirstView(pill, ^BOOL(UIView *v) {
        if (iconClass && [v isKindOfClass:iconClass]) name = glyphName(v);
        return name != nil;
    });
    return name;
}

static NSString *pillWord(UIView *pill) {
    __block NSString *word = nil;
    SGFirstView(pill, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UILabel.class]) return NO;
        NSString *text = [((UILabel *)v).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length) word = text;
        return word != nil;
    });
    return word ?: pill.accessibilityLabel;
}

// The two pills of the row, in the order they are to read on the sheet. Either may be missing: a playlist
// of someone else's has no Mix, and a build without sorting has no Sort.
static BOOL isSortGlyph(NSString *glyph) {
    NSString *name = glyph.lowercaseString;
    return [name containsString:@"sort"] || [name containsString:@"arrowupdown"] || [name containsString:@"filter"];
}

static void pillsIn(UIView *toolbar, UIView **sort, UIView **mix) {
    __block UIView *foundSort = nil, *foundMix = nil, *mixCapsule = nil;
    __block NSMutableArray<NSString *> *seen = [NSMutableArray array];
    SGForEachView(toolbar, ^(UIView *v) {
        NSString *identifier = v.accessibilityIdentifier;
        if (!mixCapsule && SGClassNamed(v.class, kMixClass)) mixCapsule = v;
        // The pills, and only the pills: the toolbar itself carries an identifier too, and the first glyph
        // under it is whichever pill comes first. On 9.2.10 most pills are controls with no identifier.
        if ((!identifier.length && ![v isKindOfClass:UIControl.class]) || isCuration(v)) return;
        if (!foundMix && [identifier containsString:kMixIdentifier]) {
            foundMix = v;
            return;
        }
        NSString *glyph = pillGlyph(v);
        if (glyph) [seen addObject:[NSString stringWithFormat:@"%@=%@", pillWord(v) ?: identifier ?: @"?", glyph]];
        if (!foundSort && isSortGlyph(glyph)) foundSort = v;
    });
    // Said once, so a build that renames the sort glyph says what it calls it instead of going quiet.
    static BOOL logged;
    if (!logged && seen.count) {
        logged = YES;
        SGLog(@"redesign playlist: the curation pills draw %@; sort %@", [seen componentsJoinedByString:@", "],
              foundSort ? @"found" : @"NOT FOUND");
    }
    *sort = foundSort;
    *mix = foundMix ?: mixCapsule;
}

void SGRPlaylistTakeSort(UIView *page, UIView *button) {
    if (page && button && objc_getAssociatedObject(page, &kSortKey) != button) {
        objc_setAssociatedObject(page, &kSortKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static char kPinnedSortKey, kPinnedSortSlotKey, kCurationSortKey;
static char kPinnedMoreForSortKey, kPinnedGroupHolderKey, kPinnedGroupGlassKey, kPinnedGroupDimKey;

static char kPinnedSortListKey, kPinnedSortFollowerKey, kSortCollapsedKey, kSortMorphGlassKey;

// The page mirror keeps its model alpha even while the persistent header
// supplies the presentation. Do not inspect its presentation opacity.
static BOOL separateSortVisible(UIView *page) {
    SGRMirrorButton *sort = objc_getAssociatedObject(page, &kPinnedSortKey);
    return sort.window && sort.source && !sort.hidden && sort.alpha > 0.01;
}
BOOL SGRPlaylistHeaderHasSort(UIView *page) {
    SGRMirrorButton *sort = objc_getAssociatedObject(page, &kPinnedSortKey);
    return sort.superview && sort.source && !sort.hidden;
}

BOOL SGRPlaylistMatchesSortRow(NSString *sortTitle, NSString *title, NSString *identifier) {
    if ([identifier isEqualToString:@"Vitrine.PlaylistMenu.Sort"]) return YES;
    if (sortTitle.length && title.length && [title localizedCaseInsensitiveCompare:sortTitle] == NSOrderedSame) return YES;
    return [identifier.lowercaseString containsString:@"sort"];
}

UIView *SGRPlaylistMoreSortSource(UIView *more, NSString **title, BOOL *visible) {
    UIView *page = more.superview;
    if (!page || objc_getAssociatedObject(page, &kPinnedMoreForSortKey) != more) {
        page = SGRPlaylistPageOf(more);
        SGRMirrorButton *pinnedMore = objc_getAssociatedObject(page, &kPinnedMoreForSortKey);
        if (!pinnedMore || (more != pinnedMore && more != pinnedMore.source && ![more isDescendantOfView:pinnedMore])) return nil;
    }
    SGRMirrorButton *sort = objc_getAssociatedObject(page, &kPinnedSortKey);
    UIView *native = sort.source ?: objc_getAssociatedObject(page, &kSortKey);
    if (title) *title = pillWord(native) ?: sort.accessibilityLabel;
    if (visible) *visible = separateSortVisible(page);
    return native;
}

// Read the same normalized offset as the other redesigned pages. A small
// hysteresis band avoids repeatedly starting a spring at the same scroll edge.
static UIScrollView *sortList(UIView *page) {
    static char kCollectionListKey;
    UIView *list = SGRFindByIdentifier(page, SGRPlaylistListIdentifier, &kPinnedSortListKey);
    if (![list isKindOfClass:UIScrollView.class])
        list = SGRFindByIdentifier(page, @"CollectionArtistView.tableView", &kCollectionListKey);
    return [list isKindOfClass:UIScrollView.class] ? (UIScrollView *)list : nil;
}

// The actual fully expanded header is not always at -adjustedContentInset.top.
// A native downward pull may move past that header position. Never learn that
// overscroll as a new resting offset: on return it would incorrectly hide Sort.
static char kSortRestOffsetKey, kSortHasScrolledKey;
static CGFloat sortScroll(UIScrollView *list) {
    if (!list) return 0;
    CGFloat nativeRest = SGRPlaylistRestingOffset(list);
    if (isfinite(nativeRest)) return MAX(0, list.contentOffset.y - nativeRest);

    // Unknown/coverless header variant: keep the original settled reference,
    // without ratcheting it downward on every rubber-band excursion.
    CGFloat offset = MAX(0, list.contentOffset.y + list.adjustedContentInset.top);
    NSNumber *rest = objc_getAssociatedObject(list, &kSortRestOffsetKey);
    BOOL moving = list.tracking || list.dragging || list.decelerating;
    BOOL hasScrolled = [objc_getAssociatedObject(list, &kSortHasScrolledKey) boolValue];
    if (!rest || (!hasScrolled && !moving)) {
        rest = @(offset);
        objc_setAssociatedObject(list, &kSortRestOffsetKey, rest, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat distance = MAX(0, offset - rest.doubleValue);
    if (moving && distance > 2 && !hasScrolled)
        objc_setAssociatedObject(list, &kSortHasScrolledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return distance;
}

static void sortVisibility(SGRMirrorButton *button, CGFloat alpha, BOOL animated) {
    button.userInteractionEnabled = alpha > 0.99;
    button.isAccessibilityElement = alpha > 0.99;
    if (fabs(button.alpha - alpha) < 0.001) return;
    if (animated && !SGRReduceMotion()) SGRAnimate(SGRMotionRespond, ^{ button.alpha = alpha; }, nil);
    else button.alpha = alpha;
}

static char kSortLikedSongsKey;

static void layoutSort(UIView *page, SGRMirrorButton *pinned, SGRMirrorButton *more, CGFloat scrolled) {
    if (!pinned || SGRGlassGroupMenuOpen(more) || SGRGlassGroupMenuOpen(pinned)) return;
    BOOL hasMore = more && !more.hidden && more.superview == page;
    UIView *holder = objc_getAssociatedObject(page, &kPinnedGroupHolderKey);
    BOOL grouped = SGBelowiOS26() && hasMore && !pinned.hidden &&
        ![objc_getAssociatedObject(page, &kSortLikedSongsKey) boolValue];
    if (!grouped) {
        pinned.sharedGlass = NO;
        more.sharedGlass = NO;
        if (holder) {
            SGRGlassGroupPillInside(holder, @[], &kPinnedGroupGlassKey, CGSizeZero);
            objc_setAssociatedObject(holder, &kSortCollapsedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // Liked Songs (or a page without More): fade in place, like Home and Search.
        sortVisibility(pinned, SGBelowiOS26() ? MAX(0, 1 - scrolled / 48) : 1, NO);
        return;
    }
    CGFloat side = SGRGlassCircleSize;
    if (!holder) {
        holder = [UIView new];
        holder.userInteractionEnabled = NO;
        holder.accessibilityElementsHidden = YES;
        holder.accessibilityIdentifier = @"Vitrine.PlaylistTrailingGroup";
        objc_setAssociatedObject(page, &kPinnedGroupHolderKey, holder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *previous = objc_getAssociatedObject(holder, &kSortCollapsedKey);
    BOOL collapsed = previous.boolValue ? scrolled > 24 : scrolled >= 48;
    BOOL changed = previous && previous.boolValue != collapsed;
    BOOL animate = changed && holder.window && SGUseLegacyGlass() && !SGRReduceMotion();
    if (animate) SGRGlassNoteLeaving(holder); // same morph as Queue Edit -> Close
    CGFloat width = collapsed ? side : 2 * side;
    // Sort is on the inner side of ⋯: at its left, and right to left at its right.
    BOOL rtl = page.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat inward = rtl ? side : -side;
    CGRect frame = CGRectMake(rtl ? CGRectGetMinX(more.frame) : CGRectGetMaxX(more.frame) - width, CGRectGetMinY(more.frame), width, side);
    CGPoint center = CGPointMake(more.center.x + (collapsed ? 0 : inward), more.center.y);
    if (previous && !changed && holder.superview == page && pinned.sharedGlass && more.sharedGlass &&
        CGRectEqualToRect(holder.frame, frame) && CGPointEqualToPoint(pinned.center, center)) return;
    if (!CGRectEqualToRect(holder.frame, frame)) holder.frame = frame;
    if (!CGPointEqualToPoint(pinned.center, center)) pinned.center = center;
    // Keep both button hit targets on the page, not inside the moving glass.
    UIView *lower = [page.subviews indexOfObjectIdenticalTo:more] < [page.subviews indexOfObjectIdenticalTo:pinned] ? more : pinned;
    NSUInteger index = [page.subviews indexOfObjectIdenticalTo:lower];
    if (holder.superview != page || index == 0 || [page.subviews indexOfObjectIdenticalTo:holder] != index - 1)
        [page insertSubview:holder belowSubview:lower];
    pinned.sharedGlass = YES;
    more.sharedGlass = YES;
    UIView *pane = SGRGlassGroupPillInside(holder, collapsed ? @[more] : rtl ? @[more, pinned] : @[pinned, more], &kPinnedGroupGlassKey, frame.size);
    SGRDarkenGlass(pane, &kPinnedGroupDimKey, side / 2, SGRBarDim);
    if (collapsed && SGUseLegacyGlass()) SGGlassInteractiveViaPeers(more, holder, pane, @[more]);
    objc_setAssociatedObject(holder, &kSortCollapsedKey, @(collapsed), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sortVisibility(pinned, collapsed ? 0 : 1, animate);
    if (animate) {
        // The sort glyph moves into the circle of ⋯ while its hit target is
        // disabled. More stays fixed. Model positions remain layout-owned.
        CASpringAnimation *slide = [CASpringAnimation animationWithKeyPath:@"position.x"];
        slide.additive = YES;
        slide.fromValue = @(collapsed ? inward : -inward);
        slide.toValue = @0;
        slide.stiffness = 320;
        slide.damping = 26;
        slide.duration = slide.settlingDuration;
        [pinned.layer addAnimation:slide forKey:@"sgr.playlist.sort.slide"];
        SGRGlassMorphFromLeaving(holder, ^UIView *(UIView *host) {
            UIView *glass = SGGlassFor(host, &kSortMorphGlassKey);
            glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            return glass;
        });
    }
}

static void placeSort(UIView *page, SGRMirrorButton *more, UIView *button) {
    static UIImage *glyph;
    if (!glyph) glyph = [UIImage systemImageNamed:@"arrow.up.arrow.down"];
    BOOL hasMore = more && !more.hidden && more.superview == page;
    SGRMirrorButton *existing = objc_getAssociatedObject(page, &kPinnedSortKey);
    if (SGRGlassGroupMenuOpen(more) || SGRGlassGroupMenuOpen(existing)) return;
    SGRMirrorButton *pinned = SGRPinnedTrailing(page, &kPinnedSortKey, button, hasMore ? 1 : 0, glyph);
    if (SGBelowiOS26() && !pinned.willActivate)
        pinned.willActivate = ^(SGRMirrorButton *sender) { SGRNotePlaylistSortSource(sender); };
    if (SGBelowiOS26() && !pinned.activateInstead)
        pinned.activateInstead = ^BOOL(SGRMirrorButton *sender) { return SGROpenLegacyPlaylistSort(sender, sender.source); };
    pinned.accessibilityLabel = button.superview.accessibilityLabel ?: button.accessibilityLabel ?: NSLocalizedString(@"Sort", nil);
    UIScrollView *list = SGBelowiOS26() ? sortList(page) : nil;
    layoutSort(page, pinned, more, sortScroll(list));
    if (!existing) SGRPlaylistSortPlaced(objc_getAssociatedObject(page, &kToolbarKey));
    __weak UIView *weakPage = page;
    SGRFollowOffset(list, &kPinnedSortFollowerKey, ^(UIScrollView *scroll) {
        UIView *live = weakPage;
        if (!live.window || ![scroll isDescendantOfView:live]) return;
        SGRMirrorButton *current = objc_getAssociatedObject(live, &kPinnedSortKey);
        SGRMirrorButton *peer = objc_getAssociatedObject(live, &kPinnedMoreForSortKey);
        if (!current) return;
        layoutSort(live, current, peer, sortScroll(scroll));
    });
}

BOOL SGRPlaylistPlaceSort(UIView *page, UIView *headerButton, UIView *moreButton, UIViewController *header) {
    if (!page) return NO;
    NSNumber *likedSongs = objc_getAssociatedObject(page, &kSortLikedSongsKey);
    if (!likedSongs && header) {
        NSString *type = SGRPlaylistFormatListType(header);
        if (type.length) {
            likedSongs = @([type isEqualToString:@"liked-songs"]);
            objc_setAssociatedObject(page, &kSortLikedSongsKey, likedSongs, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // Leave the native toolbar usable while More's source is arriving.
    if (!likedSongs.boolValue && (moreButton.superview != page || moreButton.hidden)) return NO;
    SGRPlaylistTakeSort(page, headerButton);
    objc_setAssociatedObject(page, &kPinnedSortSlotKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(page, &kPinnedMoreForSortKey, moreButton, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *toolbar = objc_getAssociatedObject(page, &kToolbarKey);
    UIView *button = headerButton ?: objc_getAssociatedObject(page, &kSortKey) ?: objc_getAssociatedObject(toolbar, &kCurationSortKey);
    if (button || objc_getAssociatedObject(page, &kPinnedSortKey)) placeSort(page, (SGRMirrorButton *)moreButton, button);
    return objc_getAssociatedObject(page, &kPinnedSortKey) != nil;
}

// The cell that carries the curation row, as it lays out. Held from the page rather than from the cell: the
// list reuses the cell once it has scrolled past, and the sheet is opened from the top of a page one is
// usually well down. Held strongly for the same reason, so there is still a row to fire once the cell is gone;
// but a row Spotify has rebuilt since is a stale one, which is why the sheet asks curationIn first.
void SGRPlaylistTakeCuration(UIView *cell) {
    UIView *toolbar = SGRPlaylistCurationIn(cell);
    UIView *page = toolbar ? SGRPlaylistPageOf(cell) : nil;
    if (!page || objc_getAssociatedObject(page, &kToolbarKey) == toolbar) return;
    objc_setAssociatedObject(page, &kToolbarKey, toolbar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *sort = nil, *mix = nil;
    pillsIn(toolbar, &sort, &mix);
    objc_setAssociatedObject(toolbar, &kCurationSortKey, sort, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSNumber *slot = objc_getAssociatedObject(page, &kPinnedSortSlotKey);
    UIView *button = objc_getAssociatedObject(page, &kSortKey) ?: sort;
    if (slot && button) placeSort(page, objc_getAssociatedObject(page, &kPinnedMoreForSortKey), button);
    static BOOL logged;
    if (!logged) {
        logged = YES;
        SGLog(@"redesign playlist: the curation row is the page's, sort %@, mix %@",
              sort ? pillWord(sort) : @"not found", mix ? pillWord(mix) : @"not found");
    }
}

#pragma mark - the block on the sheet

// One row: a glyph, a word, and the whole width of the sheet to be tapped on. Spotify's own rows are drawn
// by its table, so this only has to read as one of them.
@interface SGRMenuRow : UIControl
@property (nonatomic, weak) UIView *pill;
@end

static UIFont *rowFont(void) {
    return [UIFont systemFontOfSize:[UIFont preferredFontForTextStyle:UIFontTextStyleBody].pointSize weight:UIFontWeightRegular];
}

// Taller with the accessibility text sizes, whose words are higher than the sheet's row.
static CGFloat rowHeight(void) {
    return MAX(kLeastRowHeight, ceil(rowFont().lineHeight) + 2 * kTextMargin);
}

@implementation SGRMenuRow {
    UIImageView *_glyph;
    UILabel *_word;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeScaleAspectFit;
    _glyph.tintColor = UIColor.whiteColor;
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];

    _word = [UILabel new];
    _word.textColor = UIColor.whiteColor;
    _word.font = rowFont();
    _word.userInteractionEnabled = NO;
    [self addSubview:_word];

    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(sgr_down) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(sgr_up)
   forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return self;
}

- (void)showWord:(NSString *)word symbol:(NSString *)symbol {
    if (![_word.text isEqualToString:word]) {
        _word.text = word;
        self.accessibilityLabel = word;
    }
    if (!_glyph.image) _glyph.image = [UIImage systemImageNamed:symbol];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat lead = kSideMargin + kGlyphSide + kGlyphGap;
    _glyph.frame = CGRectMake(rtl ? bounds.size.width - kSideMargin - kGlyphSide : kSideMargin,
                              round((bounds.size.height - kGlyphSide) / 2), kGlyphSide, kGlyphSide);
    _word.textAlignment = rtl ? NSTextAlignmentRight : NSTextAlignmentLeft;
    [_word sizeToFit];
    _word.frame = CGRectMake(rtl ? kSideMargin : lead, round((bounds.size.height - _word.bounds.size.height) / 2),
                             MAX(0, bounds.size.width - lead - kSideMargin), _word.bounds.size.height);
}

- (void)sgr_down {
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
}

- (void)sgr_up {
    self.backgroundColor = UIColor.clearColor;
}

@end

@interface SGRMenuBlock : UIView
@property (nonatomic, weak) UIViewController *menu;
@property (nonatomic, weak) UIView *page;
- (void)showSort:(UIView *)sort mix:(UIView *)mix select:(UIView *)select;
- (CGFloat)wantedHeight;
@end

@implementation SGRMenuBlock {
    SGRMenuRow *_sort, *_mix, *_select;
    NSArray<SGRMenuRow *> *_rows;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _sort = [[SGRMenuRow alloc] initWithFrame:CGRectZero];
    _sort.accessibilityIdentifier = @"Vitrine.PlaylistMenu.Sort";
    _mix = [[SGRMenuRow alloc] initWithFrame:CGRectZero];
    _select = [[SGRMenuRow alloc] initWithFrame:CGRectZero];
    _rows = @[_select, _sort, _mix];
    for (SGRMenuRow *row in _rows) {
        row.hidden = YES;
        [row addTarget:self action:@selector(sgr_rowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:row];
    }
    return self;
}

// The glyphs are the system's rather than Spotify's: Encore draws its own into a view of its own, and a
// copy of one is a snapshot to keep right, where these say the same thing on every build. The words
// stay Spotify's, so the rows are in the app's language.
- (void)showSort:(UIView *)sort mix:(UIView *)mix select:(UIView *)select {
    _sort.pill = sort;
    _mix.pill = mix;
    _select.pill = select;
    if (sort) [_sort showWord:pillWord(sort) symbol:@"arrow.up.arrow.down"];
    if (mix) [_mix showWord:pillWord(mix) symbol:@"slider.horizontal.3"];
    if (select) [_select showWord:pillWord(select) symbol:@"checklist"];
    _sort.hidden = sort == nil;
    _mix.hidden = mix == nil;
    _select.hidden = select == nil;
    _select.selected = select && SGRPlaylistSelecting(select);
    [self setNeedsLayout];
}

- (CGFloat)wantedHeight {
    CGFloat height = 0;
    for (SGRMenuRow *row in _rows) height += row.hidden ? 0 : rowHeight();
    return height;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat y = 0, height = rowHeight();
    for (SGRMenuRow *row in _rows) {
        if (row.hidden) continue;
        row.frame = CGRectMake(0, y, self.bounds.size.width, height);
        y += height;
    }
}

// Spotify's Sort opens a sheet of its own and its Mix changes the page under this one, so the menu closes
// first and the pill is fired once it has: firing under an open sheet would put Spotify's next sheet behind
// this one.
- (void)sgr_rowTapped:(SGRMenuRow *)row {
    UIView *pill = row.pill;
    UIViewController *menu = self.menu;
    UIView *more = objc_getAssociatedObject(self.page, &kPinnedMoreForSortKey);
    BOOL legacySort = row == _sort && SGBelowiOS26() && more.window;
    void (^fire)(void) = ^{
        if (legacySort && SGROpenLegacyPlaylistSort(more, pill)) return;
        if (legacySort) SGRNotePlaylistSortSource(more);
        SGRActivate(pill);
        static BOOL logged;
        if (!logged) {
            logged = YES;
            SGLog(@"redesign playlist: the sheet fired %@, still on screen: %@", row.accessibilityLabel,
                  pill.window ? @"yes" : @"no");
        }
    };
    UIViewController *presented = menu.navigationController ?: menu;
    if (presented.presentingViewController) [presented dismissViewControllerAnimated:!legacySort completion:fire];
    else fire();
}

@end

#pragma mark - the sheet's pass

static UITableView *tableIn(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = tableIn(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

// The curation row of the page: the one held from the cell's own pass while it is still in a window, and
// otherwise the one on the page now. A page opened and left alone can reach the sheet before the cell has
// ever run a pass, since a collection view lays out only what it has to draw, and that kept Mix off the sheet
// until the menu had been opened a few times (device 2026-09-20). And once Spotify rebuilds the header's
// cells, the held row is out of the window and its Mix pill reads and fires nothing: the row went missing,
// or stayed and did nothing. The walk is the page's live views, the cells on screen and no more, and only
// when the held row is out of the window; the held row is what is left when the walk finds none.
static UIView *curationIn(UIView *page) {
    UIView *held = objc_getAssociatedObject(page, &kToolbarKey);
    if (held.window) return held;
    UIView *found = SGFirstView(page, ^BOOL(UIView *v) { return isCuration(v); });
    if (!found) return held;
    if (found != held) objc_setAssociatedObject(page, &kToolbarKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

// The page this sheet belongs to, decided once and only from the ⋯ that opened it. What the page has to
// show is decided pass by pass below, never here: a sheet turned down because the page was not ready yet
// would stay turned down for as long as it was open.
static UIView *pageFor(UIViewController *menu) {
    id decided = objc_getAssociatedObject(menu, &kDecidedKey);
    if (decided) return decided == NSNull.null ? nil : decided;
    UIView *page = SGRPinnedMoreRecentPage();
    objc_setAssociatedObject(menu, &kDecidedKey, page ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return page;
}

static void install(UIViewController *menu) {
    UIView *root = menu.viewIfLoaded;
    UIView *page = root ? pageFor(menu) : nil;
    if (!page) return;
    UITableView *table = tableIn(root, 0);
    CGFloat width = table.bounds.size.width;
    if (!table || width <= 0) return;
    // Spotify already uses the header on some sheets; there the rows go under its own instead.
    SGRMenuBlock *block = objc_getAssociatedObject(menu, &kBlockKey);
    BOOL inFooter = block ? [objc_getAssociatedObject(block, &kBlockKey) boolValue] : NO;
    if (!block) {
        BOOL headerFree = !table.tableHeaderView || table.tableHeaderView.bounds.size.height < 1;
        inFooter = !headerFree;
        if (inFooter && table.tableFooterView && table.tableFooterView.bounds.size.height >= 1) {
            SGLog(@"redesign playlist: the sheet's header and footer are both Spotify's, sort, mix and select left out");
            objc_setAssociatedObject(menu, &kDecidedKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        block = [[SGRMenuBlock alloc] initWithFrame:CGRectZero];
        block.menu = menu;
        block.page = page;
        objc_setAssociatedObject(block, &kBlockKey, @(inFooter), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(menu, &kBlockKey, block, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // Sort is Spotify's own header button where the page has one -- one identifier, in the header, never
    // reused -- and the curation pill only where it has not, which is how it was found before the header's
    // button was (device 2026-09-20: the pill's glyph did not answer and the row went missing).
    UIView *sort = nil, *mix = nil;
    UIView *curation = curationIn(page);
    pillsIn(curation, &sort, &mix);
    UIView *select = SGRPlaylistClosesCuration() ? SGRFindByIdentifier(curation, kSelectIdentifier, &kSelectKey) : nil;
    sort = objc_getAssociatedObject(page, &kSortKey) ?: sort;
    if (separateSortVisible(page)) sort = nil;
    [block showSort:sort mix:mix select:select];
    // Nothing to show yet is not an answer: the page fills in as it lays out, and the next pass is asked
    // again rather than the sheet being written off.
    CGFloat height = [block wantedHeight];
    if (height < 1) {
        if (table.tableHeaderView == block) table.tableHeaderView = nil;
        if (table.tableFooterView == block) table.tableFooterView = nil;
        return;
    }

    UIView *placed = inFooter ? table.tableFooterView : table.tableHeaderView;
    // The size alone: the table puts its footer under the rows, so its origin is never zero there.
    if (placed == block && CGSizeEqualToSize(block.bounds.size, CGSizeMake(width, height))) return;
    block.frame = CGRectMake(0, 0, width, height);
    if (inFooter) table.tableFooterView = block;
    else table.tableHeaderView = block;
    [table invalidateIntrinsicContentSize];
    static BOOL logged;
    if (!logged) {
        logged = YES;
        SGLog(@"redesign playlist: the ⋯ sheet took %.0fpt of sort, mix and select in its %@", height,
              inFooter ? @"footer" : @"header");
    }
}

// The sheet's own chrome (SGRGlassSheetChrome), found by the "sheet-view" identifier rather than by class,
// since the presentation controller that owns it belongs to UIKit. A no-op on iOS 26.
%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    SGRGlassSheetChrome(((UIViewController *)self).viewIfLoaded);
    install((UIViewController *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
