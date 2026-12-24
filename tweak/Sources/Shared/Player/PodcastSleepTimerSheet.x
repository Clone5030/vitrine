// Adds "End of Chapter" to Spotify's own sleep timer options sheet
// (PlaybackControl_SleepTimerImpl.OptionsViewController), used by both the main
// podcast player timer button and More -> Sleep timer in the ⋯ menu.
//
// Inserted directly inside the sheet's UICollectionView right after the last item
// (matching sibling OptionCell height, font, margins, highlight, and selection style)
// while expanding the collection view's height constraint so taps hit the row cleanly
// without mutating Swift's private diffable data source.
#import <math.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGLanguage.h"
#import "Core/SGLog.h"
#import "Headers/SPTEncoreIconView.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/PodcastChapters.h"
#import "Shared/Player/SleepTimer.h"

static const CGFloat kDefaultRowHeight = 50.0;
static char kRowKey, kScrollKey, kAddedInsetKey, kObserverKey;
static char kBasePreferredSizeKey, kExtraHeightKey, kPreferredAddedKey;
static char kAddedHeightKey, kLastSetHeightKey, kInUpdateKey, kLayoutPassCountKey;

static SPTPlayerState *activePlayerState(void) {
    SPTPlayerState *reported = SGPlayerState();
    if (reported && SGURIString(reported.track.URI).length) return reported;
    id mainPlayer = SGPlayer();
    SPTPlayerState *ms = [mainPlayer respondsToSelector:@selector(state)] ? [(id<SPTPlayer>)mainPlayer state] : nil;
    if (ms && SGURIString(ms.track.URI).length) return ms;
    id karaoke = SGKaraokePlayer();
    SPTPlayerState *ks = (karaoke && karaoke != mainPlayer && [karaoke respondsToSelector:@selector(state)])
        ? [(id<SPTPlayer>)karaoke state] : nil;
    return (ks && SGURIString(ks.track.URI).length) ? ks : (reported ?: ms ?: ks);
}

static NSInteger currentPositionMsForState(SPTPlayerState *state) {
    if (state) {
        double seconds = -1;
        if (state.isPaused && [state respondsToSelector:@selector(positionAsOfTimestamp)]) {
            seconds = state.positionAsOfTimestamp;
        } else if ([state respondsToSelector:@selector(position)]) {
            seconds = state.position;
        }
        if (isfinite(seconds) && seconds >= 0) return (NSInteger)(seconds * 1000.0);
    }
    return SGKaraokePositionMs();
}

static void clearNativeTimer(void) {
    id player = SGPlayer() ?: SGKaraokePlayer();
    SPTPlayerState *state = activePlayerState();
    SPTSleepTimer *native = [state respondsToSelector:@selector(sleepTimer)] ? state.sleepTimer : nil;
    NSUInteger type = [native respondsToSelector:@selector(type)] ? native.type : 0;
    if (!type && [player respondsToSelector:@selector(state)]) {
        SPTPlayerState *ps = [(id<SPTPlayer>)player state];
        SPTSleepTimer *pn = [ps respondsToSelector:@selector(sleepTimer)] ? ps.sleepTimer : nil;
        type = [pn respondsToSelector:@selector(type)] ? pn.type : 0;
    }
    if (type != 0 && [player respondsToSelector:@selector(setSleepTimer:durationSeconds:options:loggingParams:)]) {
        SGSleepTimerNoteNativeCleared();
        @try {
            [(id<SGPlayerSleepTimerControl>)player setSleepTimer:0 durationSeconds:nil options:nil loggingParams:nil];
        } @catch (__unused NSException *e) {}
    }
}

static UIScrollView *findScrollView(UIView *view, int depth) {
    if (!view || depth > 8) return nil;
    if ([view isKindOfClass:UICollectionView.class] || [view isKindOfClass:UITableView.class]) {
        return (UIScrollView *)view;
    }
    for (UIView *sub in view.subviews) {
        UIScrollView *found = findScrollView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIScrollView *scrollViewForVC(UIViewController *vc, UIView *root) {
    NSHashTable<UIScrollView *> *box = objc_getAssociatedObject(vc, &kScrollKey);
    UIScrollView *cached = box.anyObject;
    if (cached && [cached isDescendantOfView:root]) return cached;
    UIScrollView *found = findScrollView(root, 0);
    if (found) {
        if (!box) {
            box = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(vc, &kScrollKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [box removeAllObjects];
        [box addObject:found];
    }
    return found;
}

// Encore_TextKit wraps UILabel (id=Encore.Label-internal) several levels inside
// OptionCell -> contentView -> _content -> SleepTimerOptionRow -> OBJC_ONLY_Label -> CoreLabel.
// On 9.2.10 the SleepTimerOptionRow is beside the contentView, so the search starts at the cell.
static UILabel *primaryLabelInView(UIView *view, int depth) {
    if (!view || depth > 24) return nil;
    UILabel *best = nil;
    for (UIView *sub in view.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)sub;
            if ((lbl.text.length > 0 || lbl.attributedText.length > 0)
                && (!best || lbl.bounds.size.width > best.bounds.size.width)) {
                best = lbl;
            }
        }
        UILabel *nested = primaryLabelInView(sub, depth + 1);
        if (nested && (!best || nested.bounds.size.width > best.bounds.size.width)) best = nested;
    }
    return best;
}

static UIFont *labelEffectiveFont(UILabel *lbl) {
    if (lbl.attributedText.length > 0) {
        UIFont *attrFont = [lbl.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
        if (attrFont) return attrFont;
    }
    return lbl.font;
}

static UIColor *labelEffectiveColor(UILabel *lbl, UITraitCollection *traits) {
    UIColor *color = nil;
    if (lbl.attributedText.length > 0) {
        color = [lbl.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
    }
    if (!color) color = lbl.textColor;
    if (color && traits) color = [color resolvedColorWithTraitCollection:traits];
    return color;
}

static UIView *visibleIconInView(UIView *view, int depth) {
    if (!view || depth > 24) return nil;
    Class encoreIconCls = objc_getClass("SPTEncoreIconView");
    for (UIView *sub in view.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:UIImageView.class]) {
            UIImageView *img = (UIImageView *)sub;
            if (img.image && img.bounds.size.width > 0 && img.bounds.size.width <= 36.0) return img;
        } else if (encoreIconCls && [sub isKindOfClass:encoreIconCls]) {
            if (sub.bounds.size.width > 0 && sub.bounds.size.width <= 36.0) return sub;
        }
        UIView *nested = visibleIconInView(sub, depth + 1);
        if (nested) return nested;
    }
    return nil;
}

static UIColor *iconEffectiveColor(UIView *icon, UITraitCollection *traits) {
    UIColor *color = nil;
    if ([icon respondsToSelector:@selector(foregroundColor)]) {
        color = [(SPTEncoreIconView *)icon foregroundColor];
    }
    if (!color && [icon isKindOfClass:UIImageView.class]) {
        color = ((UIImageView *)icon).tintColor;
    }
    if (color && traits) color = [color resolvedColorWithTraitCollection:traits];
    return color;
}

static BOOL isAccentGreenColor(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    if (traits) color = [color resolvedColorWithTraitCollection:traits];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
    return g > r + 0.15 && g > b + 0.15;
}

static UIFont *defaultOptionFont(void) {
    return [UIFont fontWithName:@"SpotifyMixUI-Regular" size:16.0]
        ?: [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
}

@interface SGChapterTimerRow : UIControl
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, weak) UIViewController *hostVC;
@property (nonatomic, strong) UIColor *normalTextColor;
@property (nonatomic, strong) UIColor *activeTextColor;
@property (nonatomic) BOOL useTextHighlightOnly;
@property (nonatomic) CGRect sampledTitleRect;
@property (nonatomic) BOOL sampledTitleRTL;
@property (nonatomic) CGFloat sampledTitleTrailing;
@property (nonatomic) CGRect sampledCheckRect;
@property (nonatomic) BOOL active;
@property (nonatomic) BOOL hasRendered;
- (void)applySiblingStyleFromScrollView:(UIScrollView *)scroll;
- (void)refreshActive:(BOOL)active;
@end

@implementation SGChapterTimerRow
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.isAccessibilityElement = YES;
        self.accessibilityIdentifier = @"vitrine.sleepTimer.endOfChapter";
        self.accessibilityLabel = SGL(@"End of chapter");
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.backgroundColor = UIColor.clearColor;
        self.exclusiveTouch = YES;
        _normalTextColor = UIColor.whiteColor;

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = defaultOptionFont();
        _titleLabel.textColor = _normalTextColor;
        _titleLabel.numberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.userInteractionEnabled = NO;
        _titleLabel.text = SGL(@"End of chapter");
        [self addSubview:_titleLabel];

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
        _checkView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:cfg]];
        _checkView.tintColor = [UIColor colorWithRed:0.118 green:0.843 blue:0.376 alpha:1.0];
        _checkView.contentMode = UIViewContentModeScaleAspectFit;
        _checkView.userInteractionEnabled = NO;
        _checkView.hidden = YES;
        [self addSubview:_checkView];

        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:highlighted ? 0.08 : 0.0];
}

- (void)applySiblingStyleFromScrollView:(UIScrollView *)scroll {
    NSArray<UIView *> *cells = nil;
    if ([scroll isKindOfClass:UICollectionView.class]) {
        cells = ((UICollectionView *)scroll).visibleCells;
    } else if ([scroll isKindOfClass:UITableView.class]) {
        cells = ((UITableView *)scroll).visibleCells;
    }
    if (!cells.count) return;

    Class optionCellCls = NSClassFromString(@"_TtC30PlaybackControl_SleepTimerImpl10OptionCell");
    UIView *normalCell = nil;
    UILabel *normalLabel = nil;
    UIColor *foundActiveGreen = nil;
    UIView *foundCheck = nil;
    UIView *foundCheckCell = nil;
    BOOL sawActiveTextOnlyCell = NO;

    for (UIView *cell in cells) {
        if ([scroll isKindOfClass:UICollectionView.class] && optionCellCls && ![cell isKindOfClass:optionCellCls]) continue;
        UILabel *lbl = primaryLabelInView(cell, 0);
        if (!lbl) continue;
        UIView *icon = visibleIconInView(cell, 0);
        if (icon && !foundCheck) {
            CGRect iconRect = [icon convertRect:icon.bounds toView:cell];
            if (CGRectGetMidX(iconRect) > cell.bounds.size.width * 0.5) {
                foundCheck = icon;
                foundCheckCell = cell;
            }
        }
        UIColor *lblColor = labelEffectiveColor(lbl, cell.traitCollection);
        if (isAccentGreenColor(lblColor, cell.traitCollection)) {
            if (!foundActiveGreen) foundActiveGreen = lblColor;
            if (!icon) sawActiveTextOnlyCell = YES;
        } else if (!normalCell) {
            normalCell = cell;
            normalLabel = lbl;
        }
    }
    if (!normalLabel) {
        for (UIView *cell in cells) {
            UILabel *lbl = primaryLabelInView(cell, 0);
            if (lbl) {
                normalCell = cell;
                normalLabel = lbl;
                break;
            }
        }
    }
    if (normalLabel && normalCell) {
        UIFont *font = labelEffectiveFont(normalLabel);
        if (font && ![_titleLabel.font isEqual:font]) {
            _titleLabel.font = font;
        }
        _titleLabel.textAlignment = normalLabel.textAlignment;
        UIColor *lblColor = labelEffectiveColor(normalLabel, normalCell.traitCollection);
        if (lblColor && !isAccentGreenColor(lblColor, normalCell.traitCollection)) {
            _normalTextColor = lblColor;
        }
        // Convert directly into self's coordinate space so scroll/cell frame offsets or contentInset.left cannot double-indent.
        BOOL canConvert = (self.superview != nil && normalLabel.superview != nil && self.bounds.size.width > 0.0);
        CGRect rectInSelf = canConvert ? [normalLabel convertRect:normalLabel.bounds toView:self] : CGRectZero;
        CGRect rectInCell = [normalLabel convertRect:normalLabel.bounds toView:normalCell];
        BOOL isRTL = ([UIView userInterfaceLayoutDirectionForSemanticContentAttribute:normalCell.semanticContentAttribute] == UIUserInterfaceLayoutDirectionRightToLeft);
        BOOL saneX = isRTL
            ? (rectInSelf.origin.x >= 0.0 && CGRectGetMaxX(rectInSelf) <= self.bounds.size.width + 1.0)
            : (rectInSelf.origin.x >= -1.0 && rectInSelf.origin.x < self.bounds.size.width * 0.45);
        if (canConvert && saneX && !CGRectIsEmpty(rectInSelf)) {
            CGRect rect = CGRectMake(MAX(0.0, rectInSelf.origin.x), rectInCell.origin.y, rectInSelf.size.width, rectInSelf.size.height);
            if (!CGRectEqualToRect(_sampledTitleRect, rect)) {
                _sampledTitleRect = rect;
                _sampledTitleRTL = isRTL;
                _sampledTitleTrailing = MAX(0.0, self.bounds.size.width - CGRectGetMaxX(rectInSelf));
                [self setNeedsLayout];
            }
        }
    }
    if (foundCheck && foundCheckCell) {
        BOOL canConvert = (self.superview != nil && foundCheck.superview != nil && self.bounds.size.width > 0.0);
        CGRect crectInSelf = canConvert ? [foundCheck convertRect:foundCheck.bounds toView:self] : CGRectZero;
        CGRect crectInCell = [foundCheck convertRect:foundCheck.bounds toView:foundCheckCell];
        if (canConvert && !CGRectIsEmpty(crectInSelf)) {
            CGRect crect = CGRectMake(crectInSelf.origin.x, crectInCell.origin.y, crectInSelf.size.width, crectInSelf.size.height);
            if (!CGRectEqualToRect(_sampledCheckRect, crect)) {
                _sampledCheckRect = crect;
                [self setNeedsLayout];
            }
        }
        UIColor *checkColor = iconEffectiveColor(foundCheck, foundCheckCell.traitCollection);
        if (checkColor) _checkView.tintColor = checkColor;
        _useTextHighlightOnly = NO;
    } else if (sawActiveTextOnlyCell && foundActiveGreen) {
        _activeTextColor = foundActiveGreen;
        _useTextHighlightOnly = YES;
    }
}

- (void)refreshActive:(BOOL)active {
    NSString *heading = SGL(@"End of chapter");
    if (![_titleLabel.text isEqualToString:heading]) _titleLabel.text = heading;
    UIColor *desiredColor = (active && _useTextHighlightOnly && _activeTextColor) ? _activeTextColor : _normalTextColor;
    BOOL showCheck = active && !_useTextHighlightOnly;
    if (_hasRendered && _active == active && [_titleLabel.textColor isEqual:desiredColor] && _checkView.hidden == !showCheck) return;
    _hasRendered = YES;
    _active = active;
    _titleLabel.textColor = desiredColor;
    _checkView.hidden = !showCheck;
    self.accessibilityLabel = heading;
    self.accessibilityTraits = UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : 0);
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (CGRectIsEmpty(_sampledTitleRect) && [self.superview isKindOfClass:UIScrollView.class]) {
        [self applySiblingStyleFromScrollView:(UIScrollView *)self.superview];
    }
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    UIView *root = self.hostVC.viewIfLoaded;
    CGFloat originInRootX = (root && self.superview) ? [self convertRect:self.bounds toView:root].origin.x : self.frame.origin.x;
    CGFloat fallbackEdge = MAX(0.0, 24.0 - originInRootX);
    if (!CGRectIsEmpty(_sampledCheckRect)) {
        _checkView.frame = CGRectMake(_sampledCheckRect.origin.x, (h - _sampledCheckRect.size.height) * 0.5,
                                      _sampledCheckRect.size.width, _sampledCheckRect.size.height);
    } else {
        CGFloat checkEdge = !CGRectIsEmpty(_sampledTitleRect)
            ? MAX(16.0, _sampledTitleTrailing > 0 ? _sampledTitleTrailing : _sampledTitleRect.origin.x)
            : fallbackEdge;
        _checkView.frame = CGRectMake(_sampledTitleRTL ? checkEdge : (w - 20.0 - checkEdge), (h - 20.0) * 0.5, 20.0, 20.0);
    }
    CGFloat textH = !CGRectIsEmpty(_sampledTitleRect) ? _sampledTitleRect.size.height : 22.0;
    CGFloat textY = !CGRectIsEmpty(_sampledTitleRect) ? _sampledTitleRect.origin.y : (h - textH) * 0.5;
    if (!CGRectIsEmpty(_sampledTitleRect) && _sampledTitleRTL) {
        CGFloat minLeft = _checkView.hidden ? _sampledTitleTrailing : CGRectGetMaxX(_checkView.frame) + 8.0;
        CGFloat maxRight = MAX(minLeft, w - _sampledTitleTrailing);
        _titleLabel.frame = CGRectMake(minLeft, textY, MAX(0.0, maxRight - minLeft), textH);
    } else {
        CGFloat textX = !CGRectIsEmpty(_sampledTitleRect) ? _sampledTitleRect.origin.x : fallbackEdge;
        CGFloat maxRight = _checkView.hidden ? (w - textX) : MAX(textX, _checkView.frame.origin.x - 8.0);
        _titleLabel.frame = CGRectMake(textX, textY, MAX(0.0, maxRight - textX), textH);
    }
}

- (void)tapped {
    BOOL turningOff = (SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter);
    clearNativeTimer();
    SGSetSleepTimer(turningOff ? SGSleepTimerOff : SGSleepTimerEndOfChapter, 0);
    SGPodcastChapterTrace(@"sheet: End of chapter %@", turningOff ? @"off" : @"on");
    [self.hostVC dismissViewControllerAnimated:YES completion:nil];
}
@end

static NSLayoutConstraint *collectionHeightConstraint(UIScrollView *scroll) {
    if (!scroll) return nil;
    for (NSLayoutConstraint *c in scroll.constraints) {
        if (c.isActive && c.firstItem == scroll && c.firstAttribute == NSLayoutAttributeHeight
            && c.secondItem == nil && c.relation == NSLayoutRelationEqual) {
            return c;
        }
    }
    for (UIView *anc = scroll.superview; anc; anc = anc.superview) {
        for (NSLayoutConstraint *c in anc.constraints) {
            if (c.isActive && c.firstItem == scroll && c.firstAttribute == NSLayoutAttributeHeight
                && c.secondItem == nil && c.relation == NSLayoutRelationEqual) {
                return c;
            }
        }
    }
    return nil;
}

static void setScrollExtraInset(UIScrollView *scroll, CGFloat extra) {
    if (!scroll) return;
    CGFloat prev = [objc_getAssociatedObject(scroll, &kAddedInsetKey) doubleValue];
    if (fabs(prev - extra) < 0.5) return;
    UIEdgeInsets inset = scroll.contentInset;
    inset.bottom += (extra - prev);
    scroll.contentInset = inset;
    UIEdgeInsets ind = scroll.verticalScrollIndicatorInsets;
    ind.bottom += (extra - prev);
    scroll.verticalScrollIndicatorInsets = ind;
    objc_setAssociatedObject(scroll, &kAddedInsetKey, @(extra), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void setExtraHeight(UIViewController *vc, CGFloat extra, BOOL applyPreferred) {
    CGFloat prev = [objc_getAssociatedObject(vc, &kExtraHeightKey) doubleValue];
    if (fabs(prev - extra) < 0.5) return;
    objc_setAssociatedObject(vc, &kExtraHeightKey, @(extra), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (extra <= 0.0) {
        objc_setAssociatedObject(vc, &kPreferredAddedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!applyPreferred) return;
    NSValue *baseVal = objc_getAssociatedObject(vc, &kBasePreferredSizeKey);
    if (baseVal) {
        CGSize base = baseVal.CGSizeValue;
        if (base.height > 0) [vc setPreferredContentSize:base];
    } else if (vc.parentViewController) {
        [vc.parentViewController preferredContentSizeDidChangeForChildContentContainer:vc];
    }
}

// Expands collectionView's height constraint so SGChapterTimerRow sits inside collectionView.bounds
// (UIKit hit-testing ignores subviews outside bounds). Returns YES if the constraint changed.
static BOOL applyCollectionHeight(UIViewController *vc, NSLayoutConstraint *hConst, CGFloat extraBottom, CGFloat rowBottom, BOOL *coversExtraOut) {
    if (coversExtraOut) *coversExtraOut = NO;
    if (!hConst) return NO;
    NSNumber *lastSet = objc_getAssociatedObject(hConst, &kLastSetHeightKey);
    CGFloat prevAdded = [objc_getAssociatedObject(hConst, &kAddedHeightKey) doubleValue];
    BOOL matchesLast = lastSet && fabs(lastSet.doubleValue - hConst.constant) < 0.5;
    CGFloat baseH = matchesLast ? (hConst.constant - prevAdded) : hConst.constant;
    if (baseH <= 0.0) return NO;

    CGFloat desired = (extraBottom > 0.0) ? MAX(baseH + extraBottom, rowBottom) : baseH;
    if (extraBottom > 0.0) {
        // Loop guard: if Spotify resets the constraint during repeated layout passes, fall back cleanly.
        NSInteger passes = [objc_getAssociatedObject(vc, &kLayoutPassCountKey) integerValue];
        if (lastSet && !matchesLast && passes >= 2) {
            return NO;
        }
        if (lastSet && !matchesLast) {
            objc_setAssociatedObject(vc, &kLayoutPassCountKey, @(passes + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (coversExtraOut) *coversExtraOut = (extraBottom > 0.0);
    if (fabs(hConst.constant - desired) < 0.5) return NO;
    hConst.constant = desired;
    objc_setAssociatedObject(hConst, &kAddedHeightKey, @(desired - baseH), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(hConst, &kLastSetHeightKey, @(desired), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static NSIndexPath *lastIndexPath(UICollectionView *cv) {
    for (NSInteger s = cv.numberOfSections - 1; s >= 0; s--) {
        NSInteger n = [cv numberOfItemsInSection:s];
        if (n > 0) return [NSIndexPath indexPathForItem:n - 1 inSection:s];
    }
    return nil;
}

static void updateChapterRow(UIViewController *vc, BOOL allowLayout) {
    if (objc_getAssociatedObject(vc, &kInUpdateKey)) return;
    objc_setAssociatedObject(vc, &kInUpdateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIView *root = vc.viewIfLoaded;
    SPTPlayerState *state = activePlayerState();
    NSString *uri = SGURIString(state.track.URI);
    BOOL isEpisode = [uri hasPrefix:@"spotify:episode:"];
    BOOL active = (SGSleepTimerCurrentMode() == SGSleepTimerEndOfChapter);
    NSInteger posMs = currentPositionMsForState(state);
    SGPodcastChapter *chapter = isEpisode ? SGPodcastChapterAt(state, posMs) : nil;
    if (isEpisode && !SGPodcastChaptersForURI(uri)) {
        SGPodcastChaptersPrefetch(uri);
    }

    SGChapterTimerRow *row = objc_getAssociatedObject(vc, &kRowKey);
    BOOL shouldShow = isEpisode && (chapter != nil || (active && !SGPodcastChaptersFailedForURI(uri)));
    UIScrollView *scroll = (root && (shouldShow || row)) ? scrollViewForVC(vc, root) : nil;
    NSLayoutConstraint *hConst = collectionHeightConstraint(scroll);

    if (!shouldShow) {
        if (row && !row.hidden) row.hidden = YES;
        if (scroll) setScrollExtraInset(scroll, 0.0);
        applyCollectionHeight(vc, hConst, 0.0, 0.0, NULL);
        setExtraHeight(vc, 0.0, YES);
        objc_setAssociatedObject(vc, &kLayoutPassCountKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(vc, &kInUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!root || !scroll) {
        setExtraHeight(vc, kDefaultRowHeight, YES);
        objc_setAssociatedObject(vc, &kInUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (allowLayout && [scroll isKindOfClass:UICollectionView.class] && root.bounds.size.width > 0) {
        UICollectionView *cv = (UICollectionView *)scroll;
        if (cv.numberOfSections > 0 && cv.visibleCells.count == 0) {
            [root layoutIfNeeded];
        }
    }

    CGRect rowFrame = CGRectZero;
    CGFloat extraBottom = 0.0;
    BOOL hasItems = NO;

    if ([scroll isKindOfClass:UICollectionView.class]) {
        UICollectionView *cv = (UICollectionView *)scroll;
        NSIndexPath *lastPath = lastIndexPath(cv);
        if (lastPath) {
            UICollectionViewLayout *layout = cv.collectionViewLayout;
            CGRect lastFrame = [layout layoutAttributesForItemAtIndexPath:lastPath].frame;
            if (!CGRectIsEmpty(lastFrame)) {
                hasItems = YES;
                CGFloat spacing = 0.0;
                if (lastPath.item > 0) {
                    NSIndexPath *prevPath = [NSIndexPath indexPathForItem:lastPath.item - 1 inSection:lastPath.section];
                    CGRect prevFrame = [layout layoutAttributesForItemAtIndexPath:prevPath].frame;
                    if (!CGRectIsEmpty(prevFrame)) {
                        spacing = MAX(0.0, lastFrame.origin.y - CGRectGetMaxY(prevFrame));
                    }
                }
                CGFloat rowH = lastFrame.size.height > 0 ? lastFrame.size.height : kDefaultRowHeight;
                rowFrame = CGRectMake(0.0, CGRectGetMaxY(lastFrame) + spacing, cv.bounds.size.width, rowH);
                extraBottom = rowH + spacing;
            }
        }
    } else if ([scroll isKindOfClass:UITableView.class]) {
        UITableView *tv = (UITableView *)scroll;
        if (tv.numberOfSections > 0) {
            hasItems = YES;
            CGFloat rowH = tv.rowHeight > 0 ? tv.rowHeight : kDefaultRowHeight;
            rowFrame = CGRectMake(0.0, tv.contentSize.height, tv.bounds.size.width, rowH);
            extraBottom = rowH;
        }
    }

    if (!hasItems || scroll.bounds.size.width <= 0) {
        if (row && !row.hidden) row.hidden = YES;
        setScrollExtraInset(scroll, 0.0);
        setExtraHeight(vc, kDefaultRowHeight, YES);
        objc_setAssociatedObject(vc, &kInUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    if (!row) {
        row = [[SGChapterTimerRow alloc] initWithFrame:CGRectZero];
        row.hostVC = vc;
        objc_setAssociatedObject(vc, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (row.superview != scroll) [scroll addSubview:row];
    if (scroll.subviews.lastObject != row) [scroll bringSubviewToFront:row];
    if (!CGRectEqualToRect(row.frame, rowFrame)) row.frame = rowFrame;
    [row applySiblingStyleFromScrollView:scroll];
    [row refreshActive:active];
    if (row.hidden) row.hidden = NO;
    setScrollExtraInset(scroll, extraBottom);

    BOOL coversExtra = NO;
    BOOL heightChanged = applyCollectionHeight(vc, hConst, extraBottom, CGRectGetMaxY(rowFrame), &coversExtra);
    if (coversExtra) {
        setExtraHeight(vc, 0.0, NO);
        if (heightChanged && allowLayout && root.bounds.size.width > 0) {
            [root setNeedsLayout];
            [root layoutIfNeeded];
        }
    } else {
        setExtraHeight(vc, extraBottom, YES);
    }
    objc_setAssociatedObject(vc, &kInUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void watchChaptersForVC(UIViewController *vc) {
    if (objc_getAssociatedObject(vc, &kObserverKey)) return;
    __weak UIViewController *weakVC = vc;
    id token = [NSNotificationCenter.defaultCenter addObserverForName:SGPodcastChaptersDidLoadNotification
                                                               object:nil
                                                                queue:nil
                                                           usingBlock:^(NSNotification *note) {
        dispatch_block_t apply = ^{
            UIViewController *strongVC = weakVC;
            if (!strongVC) return;
            if ([note.object isEqual:SGURIString(activePlayerState().track.URI)]) {
                updateChapterRow(strongVC, YES);
            }
        };
        if (NSThread.isMainThread) apply();
        else dispatch_async(dispatch_get_main_queue(), apply);
    }];
    objc_setAssociatedObject(vc, &kObserverKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%hook _TtC30PlaybackControl_SleepTimerImpl21OptionsViewController

- (CGSize)preferredContentSize {
    CGSize size = %orig;
    if (objc_getAssociatedObject(self, &kPreferredAddedKey)) return size;
    CGFloat extra = [objc_getAssociatedObject(self, &kExtraHeightKey) doubleValue];
    return (extra > 0 && size.height > 0) ? CGSizeMake(size.width, size.height + extra) : size;
}

- (void)setPreferredContentSize:(CGSize)size {
    objc_setAssociatedObject(self, &kBasePreferredSizeKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat extra = [objc_getAssociatedObject(self, &kExtraHeightKey) doubleValue];
    BOOL added = (extra > 0 && size.height > 0);
    if (added) size.height += extra;
    objc_setAssociatedObject(self, &kPreferredAddedKey, added ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(size);
}

- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    watchChaptersForVC(vc);
    updateChapterRow(vc, YES);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    watchChaptersForVC(vc);
    updateChapterRow(vc, YES);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    updateChapterRow((UIViewController *)self, YES);
}

- (void)viewDidLayoutSubviews {
    %orig;
    updateChapterRow((UIViewController *)self, NO);
}

- (void)dealloc {
    id token = objc_getAssociatedObject(self, &kObserverKey);
    if (token) [NSNotificationCenter.defaultCenter removeObserver:token];
    %orig;
}

%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC30PlaybackControl_SleepTimerImpl21OptionsViewController"]);
}
