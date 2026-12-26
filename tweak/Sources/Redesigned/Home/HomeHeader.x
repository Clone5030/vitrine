// Home redesign: the header the way the Music app has it. The filter pills (All, Music, Podcasts) go and
// a large title takes their place at the leading edge; the avatar that opens the side drawer moves to the
// trailing edge; the scrim Spotify lays behind the header goes too, the soft scroll edge (Kit/SGREdgeEffect.x)
// being what keeps the page scrolling under it soft; the title itself scrolls away (followScroll), or stays
// with the feed's hard edge under it (keepTitle).
//
// Tree (trees/clean/home/10.txt:3018-3051): FunkisViewController's view holds a 402x112 UIView around
// Reprise_LiquidGlassKit LiquidGlass.GradientView (the scrim) and, at {0, 62}, an
// ElementView<HomeHeaderElement> 402x50 holding HomeHeaderView > UIStackView {0, 8} 402x34 of two arranged
// views: ListeningActivity_ElementsKit.AdaptiveFaceContainer {16, 0} 32x34 (the avatar, an EncoreButton in 9.1.90,
// id=Components.UI.SideDrawerButton) and LiquidGlass.LeadingFadeMaskView {48, 1} 354x32 around
// Home_PillUIKit.PillScrollView.
//
// The avatar moves by the stack's layout direction rather than by a frame of ours. Right to left, the stack
// lays its first view out at the trailing edge itself on every pass, whatever width the face container
// takes when friends listening show beside the avatar; its leading margin, 16pt, is the one Spotify gives
// the header in a right to left language. The pills stay in the stack with no alpha rather than hidden,
// the way the redesign takes any view out of a stack Spotify arranges (Kit/SGRRestyle.h).
//
// The title is Spotify's own name for the tab, read off its tab bar item, so it follows the app's language.
#import "Core/SGCore.h"
#import "Settings/SGMotion.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Navigation/BarTabs.h"
#import "Shared/Navigation/StockTabs.h"
#import "Shared/Player/PlayerEvents.h"
#import "Home.h"

static char kTitleKey, kPillGlassKey, kPillDimKey, kGlassKey, kButtonsKey, kConnectKey, kTintKey, kWatchKey;
// The title row's pill: a glass capsule around the filter button and the avatar, 44pt tall, as the reference has
// it; the menu drives Spotify's own filter chips, hidden in the stack, and offers the device picker when Spotify
// has one (a now playing bar) and the large shelf's Show all while its heading is gone (HomeTopPicks.x).
static const CGFloat kPillHeight = 44, kPillButton = 44, kPillPad = 6;
// The same pill on Home, Search and the Library: each end's icon centred half the height in from that end, and the
// icons 48pt apart, as the Library's 48pt buttons stand. From the avatar's edge to the filter's centre is 48 less half
// its 32pt. Spotify's row is 1pt under the other two headers' rows, and is lifted by that.
static const CGFloat kPillFaceGap = 32, kRowLift = 1;
// The page's color behind the title (SGRHomeSetPageTint), fading to black over this height.
static const CGFloat kTintHeight = 480;

@interface SGRHomeFilterButton : UIButton
@end

@implementation SGRHomeFilterButton
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    SGRGlassGroupMenuTransition(self, YES, animator, NO);
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    SGRGlassGroupMenuTransition(self, NO, animator, NO);
}
@end

// The pill's buttons sit above Spotify's stack, which would take every touch in the header otherwise; a touch
// outside a button goes through to the avatar under them.
@interface SGRHomePillButtons : UIView
@property (nonatomic, strong) SGRHomeFilterButton *filter;
@end
@implementation SGRHomePillButtons
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface SGRHomeTintView : UIView
@end
@implementation SGRHomeTintView
+ (Class)layerClass {
    return CAGradientLayer.class;
}
@end
static NSString *sg_tabName;

static void vanish(UIView *view) {
    if (!view) return;
    if (view.alpha != 0) view.alpha = 0;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static UIView *childNamed(UIView *host, NSString *marker) {
    for (UIView *sub in host.subviews) {
        if (SGClassNamed(sub.class, marker)) return sub;
    }
    return nil;
}

// "Home" until the bar has its tabs. By the tab's identity: its accessibility identifier is in Spotify's language too.
static NSString *tabName(void) {
    if (sg_tabName) return sg_tabName;
    UIView *item = SGBarTab(@"tab:home");
    if (!item) return SGBarTabOpen ? SGStockTabTitle(@"tab:home") : @"Home";
    __block NSString *name = nil;
    SGFirstView(item, ^BOOL(UIView *v) {
        if ([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length) name = ((UILabel *)v).text;
        return name != nil;
    });
    if (!name) return @"Home";
    sg_tabName = [name copy];
    SGLog(@"redesign home: title \"%@\" from the tab bar", sg_tabName);
    return sg_tabName;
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
        title.autoresizingMask = UIViewAutoresizingFlexibleWidth;   // its pass tells of the header's new width (layoutHeader)
        objc_setAssociatedObject(header, &kTitleKey, title, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (title.superview != header) [header addSubview:title];
    return title;
}

// The header's views, found once: the page lays out again as it appears, and the walk names classes.
static __weak UIView *sg_header;
static __weak UIStackView *sg_stack;
// The stack's place the header was last laid out for.
static CGRect sg_stackPlace;
static CGFloat sg_headerWidth;   // the header's width at that pass
// Spotify's feed chip can finish its state transition after the menu is
// dismissed. Remember the selection made *through this menu* so reopening it
// immediately shows one checked action even while the hidden chip is stale.
// Reset on a different Spotify header stack; Legacy also reconciles with
// Spotify and invalidates the pending selection on a Home tab tap.
static __weak UIStackView *sg_filterSelectionStack;
static NSString *sg_filterSelectionID;
// Legacy keeps the optimistic selection only while Spotify handles a menu tap.
static CFTimeInterval sg_filterSelectionDeadline;

void SGRHomeLegacyResetFilterSelection(void) {
    sg_filterSelectionID = nil;
    sg_filterSelectionDeadline = 0;
}
static __weak UIView *sg_scrim;
static UIControl *connectButton(UIView *window);

#pragma mark - the pill

// Spotify's filter chips (All, Music, Podcasts, Audiobooks), controls in the stack's hidden pill scroller, in
// their order there.
static NSArray<UIControl *> *chips(UIStackView *stack) {
    NSMutableArray<UIControl *> *found = [NSMutableArray array];
    SGForEachView(stack, ^(UIView *v) {
        if ([v.accessibilityIdentifier hasPrefix:@"home-feed-"] && [v isKindOfClass:UIControl.class]) [found addObject:(UIControl *)v];
    });
    return [found sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat xa = [a convertRect:a.bounds toView:stack].origin.x, xb = [b convertRect:b.bounds toView:stack].origin.x;
        return xa < xb ? NSOrderedAscending : xa > xb ? NSOrderedDescending : NSOrderedSame;
    }];
}

// The chip in effect: selected, or drawn solid with its glass hidden (home-feed-default, trees 2026-10-11).
static BOOL chosen(UIControl *chip) {
    if (chip.selected) return YES;
    return SGFirstView(chip, ^BOOL(UIView *v) {
        return SGClassNamed(v.class, @"ChipGlassView") && v.hidden;
    }) != nil;
}

// The Following feed (Music, then Following): new releases from followed artists, Spotify's own list and not a Home
// to declutter (issue #222). Its chip is in the header of the page around `view`; read live, since the header's
// hooks only install with the Home look on.
static char kFollowingHeaderKey, kMusicChipKey, kFollowingChipKey;
static BOOL chipChosen(UIView *header, NSString *identifier, const void *key) {
    UIView *chip = SGRFindByIdentifier(header, identifier, key);
    return [chip isKindOfClass:UIControl.class] && chosen((UIControl *)chip);
}
BOOL SGRHomeFollowingFeed(UIView *view) {
    UIResponder *r = view;
    while (r && !([r isKindOfClass:UIViewController.class] && SGClassNamed(r.class, @"FunkisViewController"))) r = r.nextResponder;
    UIView *header = SGFindRemembered(((UIViewController *)r).view, &kFollowingHeaderKey, ^BOOL(UIView *v) {
        return SGClassNamed(v.class, @"HomeHeaderElement");
    });
    // The Following chip is there only while Music is chosen; the Music chip always is, so neither lookup misses.
    return chipChosen(header, @"home-feed-music-chip", &kMusicChipKey) &&
           chipChosen(header, @"home-feed-music-following-chip", &kFollowingChipKey);
}

static NSString *nativeFilterSelection(NSArray<UIControl *> *available) {
    if (SGBelowiOS26() && SGUseLegacyGlass()) {
        __block NSString *painted = nil;
        __block BOOL ambiguous = NO;
        SGForEachView(sg_stack, ^(UIView *view) {
            NSString *identifier = view.accessibilityIdentifier;
            if (![identifier hasPrefix:@"home-feed-"] ||
                !SGClassNamed(view.class, @"PillView")) return;
            UIColor *color = view.backgroundColor;
            if (!color && view.layer.backgroundColor) color = [UIColor colorWithCGColor:view.layer.backgroundColor];
            CGFloat h = 0, saturation = 0, brightness = 0, alpha = 0;
            if (![color getHue:&h saturation:&saturation brightness:&brightness alpha:&alpha] ||
                saturation <= 0.16 || brightness <= 0.32 || alpha <= 0.4) return;
            if (painted && ![painted isEqualToString:identifier]) ambiguous = YES;
            painted = identifier;
        });
        if (painted && !ambiguous) {
            for (UIControl *chip in available)
                if ([chip.accessibilityIdentifier isEqualToString:painted]) return painted;
        }
    }
    for (UIControl *chip in available) {
        if (chosen(chip)) return chip.accessibilityIdentifier;
    }
    return nil;
}

static BOOL legacyFilterSelection(void) {
    return SGBelowiOS26() && SGUseLegacyGlass();
}

// Acknowledge a menu tap as soon as the native chip catches up. The deadline
// also bounds a failed or superseded tap without installing a timer.
static void reconcileLegacyFilterSelection(NSString *nativeSelection) {
    if (!legacyFilterSelection() || !sg_filterSelectionID) return;
    if (sg_filterSelectionStack != sg_stack ||
        [nativeSelection isEqualToString:sg_filterSelectionID] ||
        CACurrentMediaTime() >= sg_filterSelectionDeadline)
        SGRHomeLegacyResetFilterSelection();
}

static NSArray<UIMenuElement *> *menuElements(void) {
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    NSMutableArray<UIMenuElement *> *filters = [NSMutableArray array];
    if (sg_filterSelectionStack != sg_stack) {
        sg_filterSelectionStack = sg_stack;
        SGRHomeLegacyResetFilterSelection();
    }
    NSArray<UIControl *> *available = chips(sg_stack);
    NSString *nativeSelection = nativeFilterSelection(available);
    BOOL legacy = legacyFilterSelection();
    reconcileLegacyFilterSelection(nativeSelection);
    NSString *selected = legacy ? (sg_filterSelectionID ?: nativeSelection) : nativeSelection;
    for (UIControl *chip in available) {
        __weak UIControl *weakChip = chip;
        NSString *chipID = [chip.accessibilityIdentifier copy];
        UIAction *action = [UIAction actionWithTitle:chip.accessibilityLabel ?: @"" image:nil identifier:nil handler:^(UIAction *a) {
            UIControl *live = weakChip;
            if (!live) return;
            if (legacyFilterSelection()) {
                sg_filterSelectionStack = sg_stack;
                sg_filterSelectionID = chipID;
                sg_filterSelectionDeadline = CACurrentMediaTime() + 0.8;
            }
            SGRActivate(live);
        }];
        action.state = (legacy ? [chipID isEqualToString:selected] : chosen(chip)) ? UIMenuElementStateOn : UIMenuElementStateOff;
        [filters addObject:action];
    }
    if (filters.count) [elements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:filters]];
    NSMutableArray<UIMenuElement *> *more = [NSMutableArray array];
    UIControl *connect = connectButton(sg_header.window);
    if (connect) {
        __weak UIControl *weakConnect = connect;
        [more addObject:[UIAction actionWithTitle:SGL(@"Devices") image:[UIImage systemImageNamed:@"hifispeaker"] identifier:nil handler:^(UIAction *a) {
            if (weakConnect) SGRActivate(weakConnect);
        }]];
    }
    NSString *title = nil;
    UIControl *showAll = SGRHomeTopPicksShowAll(&title);
    if (showAll) {
        __weak UIControl *weakShowAll = showAll;
        [more addObject:[UIAction actionWithTitle:title.length ? [NSString stringWithFormat:SGL(@"Show all · %@"), title] : SGL(@"Show all")
                                            image:[UIImage systemImageNamed:@"rectangle.stack"] identifier:nil handler:^(UIAction *a) {
            if (weakShowAll) SGRActivate(weakShowAll);
        }]];
    }
    if (more.count) [elements addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:more]];
    return elements;
}

// Spotify's device picker button, in the now playing bar (Components.ConnectButtonOutputSwitcher > UIButton,
// trees 2026-10-11); nil without a bar.
static UIControl *connectButton(UIView *window) {
    UIView *holder = window ? SGRFindByIdentifier(window, @"Components.ConnectButtonOutputSwitcher", &kConnectKey) : nil;
    __block UIControl *button = [holder isKindOfClass:UIControl.class] ? (UIControl *)holder : nil;
    if (!button) SGFirstView(holder, ^BOOL(UIView *v) {
        if ([v isKindOfClass:UIControl.class]) button = (UIControl *)v;
        return button != nil;
    });
    return button;
}

static SGRHomeFilterButton *pillButton(NSString *symbol, NSString *label) {
    SGRHomeFilterButton *button = [SGRHomeFilterButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = SGRPrimary();
    button.accessibilityLabel = label;
    // The menu takes the appearance of its button; outside Spotify's navigation stacks that is the system's.
    button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return button;
}

static SGRHomePillButtons *buttonsIn(UIView *header) {
    SGRHomePillButtons *buttons = objc_getAssociatedObject(header, &kButtonsKey);
    if (!buttons) {
        buttons = [SGRHomePillButtons new];
        buttons.filter = pillButton(@"line.3.horizontal.decrease", SGL(@"Filter Home"));
        buttons.filter.menu = [UIMenu menuWithChildren:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
            completion(menuElements());
        }]]];
        buttons.filter.showsMenuAsPrimaryAction = YES;
        [buttons addSubview:buttons.filter];
        objc_setAssociatedObject(header, &kButtonsKey, buttons, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (buttons.superview != header) [header addSubview:buttons];
    else if (header.subviews.lastObject != buttons) [header bringSubviewToFront:buttons];
    return buttons;
}

static void repaintFridayRing(void);

// The pill's glass holder, which tells the Friday ring that Home is back in front.
@interface SGRHomePillHolder : UIView
@end
@implementation SGRHomePillHolder
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) repaintFridayRing();
}
@end

static UIView *glassIn(UIView *header) {
    UIView *glass = objc_getAssociatedObject(header, &kGlassKey);
    if (!glass) {
        glass = [SGRHomePillHolder new];
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(header, &kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != header) [header insertSubview:glass atIndex:0];
    else if (header.subviews.firstObject != glass) [header sendSubviewToBack:glass];
    return glass;
}

// The stack's place in the header with no transform on it (its center and bounds, which a transform leaves
// alone): Spotify animates the stack in with a transform, and the one pass this ran in on a 440pt phone saw the
// stack's frame half a width to the left, with no pass after to put the pill right.
static CGRect untransformed(UIView *view) {
    CGSize size = view.bounds.size;
    return CGRectMake(view.center.x - size.width / 2, view.center.y - size.height / 2, size.width, size.height);
}

// The avatar's place, by its center and bounds too: it carries the scroll's transform (followScroll), unless kept.
static CGRect facePlace(UIStackView *stack, UIView *face) {
    CGRect place = untransformed(stack);
    return CGRectOffset(untransformed(face), place.origin.x - stack.bounds.origin.x, place.origin.y - stack.bounds.origin.y);
}

// A view placed by bounds and center, which the scroll's transform leaves alone.
static void place(UIView *view, CGRect frame) {
    CGRect bounds = (CGRect){CGPointZero, frame.size};
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (!CGRectEqualToRect(view.bounds, bounds)) view.bounds = bounds;
    if (!CGPointEqualToPoint(view.center, center)) view.center = center;
}

// New Music Friday: the Friday ring requires a confirmed NMF banner or Home card, not merely a colored Music chip.
// A layer of the pill's glass holder, cut to a capsule's outline. It goes and comes back with the
// pill's material as the title row scrolls away (riseGlass). Legacy follows feed evidence across midnight;
// native keeps the weekday gate. It turns once as a greeting (greetWithRing) and rests after that: a frame that turns
// it while a song plays also moves the progress line at the bottom of the screen, and the system then draws all between
// the two again, so a ring that never stopped was most of what Home cost to draw.
static char kFridayKey;
static const CGFloat kFridayRing = 1.5;
static const CFTimeInterval kFridayTurn = 3, kFridayTurnDelay = 0.4;
static const NSTimeInterval kFridayAway = 30 * 60;   // out of the app this long, the ring greets again
static BOOL sg_fridayTurnDue = YES;
static const CFTimeInterval kFridaySlowTurn = 6;
static BOOL sg_fridayTurnsOn;   // SGRKeyHomeFridayRing, kept here as each step of a scroll asks: it turns without end

static BOOL sg_glassShown = YES;
static UIColor *sg_pageTint;
static UIColor *sg_fridayAccent;
static __weak UIImage *sg_fridayAccentImage;
static NSUInteger sg_fridayAccentPriority; // 2: Friday banner; 1: NMF cover card.
static NSDate *sg_fridayAccentDay; // Native mode keeps the existing Friday policy.
static __weak UIView *sg_fridayPage;
static __weak UICollectionView *sg_fridayCollection;
static NSIndexPath *sg_fridayPath;
static NSIndexPath *sg_fridayHeadingPath;

static BOOL legacyFridayEvidence(void) {
    return SGBelowiOS26() && SGUseLegacyGlass();
}

static void clearFridayEvidence(void) {
    sg_fridayAccent = nil;
    sg_fridayAccentImage = nil;
    sg_fridayAccentPriority = 0;
    sg_fridayCollection = nil;
    sg_fridayPath = nil;
    sg_fridayHeadingPath = nil;
}
static char kFridayPaletteKey;

// Spotify's PillView is a Swift view, not necessarily a UIControl. Resolve the
// real colored Music chip from the header tree instead of relying on the menu's
// UIControl-only selection helper.
static UIColor *selectedMusicAccent(void);
static UIColor *nativeMusicStrokeAccent(void);
static BOOL musicFilterSelected(void);

static BOOL isFriday(void) {
    return [NSCalendar.currentCalendar component:NSCalendarUnitWeekday fromDate:NSDate.date] == 6;
}

// Only the actual NMF content can populate the ring's accent. Scope the
// evidence to the current local Friday, including a late asynchronous sample.
static BOOL refreshFridayAccentDay(void) {
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *now = NSDate.date;
    NSDate *day = [calendar component:NSCalendarUnitWeekday fromDate:now] == 6
        ? [calendar startOfDayForDate:now] : nil;
    if (day != sg_fridayAccentDay && ![day isEqualToDate:sg_fridayAccentDay]) {
        sg_fridayAccentDay = day;
        sg_fridayAccent = nil;
        sg_fridayAccentImage = nil;
        sg_fridayAccentPriority = 0;
    }
    return day != nil;
}

static void stopRing(CALayer *ring) {
    [ring.sublayers.firstObject removeAnimationForKey:@"turn"];
}

// The open player leaves Home in the window under it: a turn begins once that has gone, and one under way stands still there
// (Shared/Player/UnderPlayer.x).
static void keepRingTurning(CALayer *ring, UIView *holder) {
    if (ring.opacity <= 0.01f || SGRReduceMotion() || NSProcessInfo.processInfo.lowPowerModeEnabled) {
        stopRing(ring);
        return;
    }
    CALayer *colors = ring.sublayers.firstObject;
    if ([colors animationForKey:@"turn"].repeatCount > 1 || SGPlayerCovers(holder.window)) return;
    sg_fridayTurnDue = NO;
    CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    turn.fromValue = @0;
    turn.toValue = @(2 * M_PI);
    turn.duration = kFridaySlowTurn;
    turn.repeatCount = HUGE_VALF;
    turn.removedOnCompletion = NO;
    turn.preferredFrameRateRange = CAFrameRateRangeMake(10, 30, 30);
    [colors addAnimation:turn forKey:@"turn"];
}

// One turn as Home first shows in a launch, and again after kFridayAway in the background. A turn that comes due with the
// title row scrolled away, under Reduce Motion or in Low Power Mode is let go. It waits for Home while another tab or the
// player, which leaves Home in the window under it, is in front.
static void greetWithRing(CALayer *ring, UIView *holder) {
    if (!sg_fridayTurnDue || !holder.window || SGPlayerIsOpen()
        || UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    sg_fridayTurnDue = NO;
    if (ring.opacity <= 0.01f || SGRReduceMotion() || NSProcessInfo.processInfo.lowPowerModeEnabled) return;
    CALayer *colors = ring.sublayers.firstObject;
    CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    turn.fromValue = @0;
    turn.toValue = @(2 * M_PI);
    turn.duration = kFridayTurn;
    turn.beginTime = [colors convertTime:CACurrentMediaTime() fromLayer:nil] + kFridayTurnDelay;
    turn.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.3 :0 :0.2 :1];
    turn.preferredFrameRateRange = CAFrameRateRangeMake(15, 30, 30);
    [colors addAnimation:turn forKey:@"turn"];
}

static BOOL showFridayRing(void) {
    return legacyFridayEvidence() ? (isFriday() || sg_fridayAccent != nil) : refreshFridayAccentDay();
}

// showFridayRing for each scroll frame: the calendar is asked at most once a second, the accent read every time.
static BOOL showFridayRingWhileScrolling(void) {
    static CFTimeInterval askedAt = -1;
    static BOOL friday;
    BOOL legacy = legacyFridayEvidence();
    CFTimeInterval now = CACurrentMediaTime();
    if (askedAt < 0 || now - askedAt >= 1) {
        friday = legacy ? isFriday() : refreshFridayAccentDay();
        askedAt = now;
    }
    return friday || (legacy && sg_fridayAccent != nil);
}

static void layoutFriday(UIView *holder, CGSize size) {
    CALayer *ring = objc_getAssociatedObject(holder, &kFridayKey);
    BOOL friday = showFridayRing() && size.width > 1;
    if (!friday) {
        stopRing(ring);
        ring.hidden = YES;
        return;
    }
    CAGradientLayer *colors;
    if (!ring) {
        ring = [CALayer layer];
        colors = [CAGradientLayer layer];
        colors.type = kCAGradientLayerConic;
        colors.startPoint = CGPointMake(0.5, 0.5);
        colors.endPoint = CGPointMake(0.5, 0);
        [ring addSublayer:colors];
        CAShapeLayer *outline = [CAShapeLayer layer];
        outline.fillColor = nil;
        outline.strokeColor = UIColor.whiteColor.CGColor;
        outline.lineWidth = kFridayRing;
        ring.mask = outline;
        ring.zPosition = 101;
        UILabel *title = sg_header ? objc_getAssociatedObject(sg_header, &kTitleKey) : nil;
        ring.opacity = title ? title.alpha : 1;
        objc_setAssociatedObject(holder, &kFridayKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    colors = (CAGradientLayer *)ring.sublayers.firstObject;
    UIColor *base = sg_fridayAccent;
    if (legacyFridayEvidence() && base)
        base = selectedMusicAccent() ?: nativeMusicStrokeAccent() ?: base;
    id palette = base ?: (id)NSNull.null;
    id previous = objc_getAssociatedObject(ring, &kFridayPaletteKey);
    if (![previous isEqual:palette] && !base) {
        UIColor *pink = [UIColor colorWithRed:1 green:0.36 blue:0.72 alpha:1], *violet = [UIColor colorWithRed:0.62 green:0.36 blue:1 alpha:1];
        UIColor *magenta = [UIColor colorWithRed:0.92 green:0.3 blue:1 alpha:1], *rose = [UIColor colorWithRed:1 green:0.55 blue:0.8 alpha:1];
        colors.colors = @[(id)pink.CGColor, (id)violet.CGColor, (id)magenta.CGColor, (id)rose.CGColor, (id)pink.CGColor];
        objc_setAssociatedObject(ring, &kFridayPaletteKey, palette, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (![previous isEqual:palette]) {
        CGFloat hue = 0, saturation = 0, brightness = 0, alpha = 0;
        if (![base getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha]) {
            hue = 0; saturation = 0; brightness = 1;
        }
        CGFloat bright = MAX(0.66, brightness), vivid = saturation > 0.08 ? MAX(0.42, saturation) : 0;
        UIColor *primary = [base colorWithAlphaComponent:1];
        UIColor *light = [UIColor colorWithHue:hue saturation:vivid * 0.55 brightness:MIN(1, bright * 1.16) alpha:1];
        UIColor *deep = [UIColor colorWithHue:hue saturation:vivid brightness:MAX(0.42, bright * 0.74) alpha:1];
        // A conic light/shade sweep of one hue, not a pink-violet rainbow.
        colors.colors = @[(id)primary.CGColor, (id)light.CGColor,
                          (id)primary.CGColor, (id)deep.CGColor, (id)primary.CGColor];
        objc_setAssociatedObject(ring, &kFridayPaletteKey, palette, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (ring.superlayer != holder.layer) [holder.layer addSublayer:ring];
    if (ring.hidden) {
        // The title may have scrolled while waiting for the NMF response.
        UILabel *title = sg_header ? objc_getAssociatedObject(sg_header, &kTitleKey) : nil;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        ring.opacity = title ? title.alpha : 1;
        ring.hidden = NO;
        [CATransaction commit];
    }
    CGRect bounds = (CGRect){CGPointZero, size};
    if (!CGRectEqualToRect(ring.frame, bounds)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        ring.frame = bounds;
        // Square and wider than the pill, so it covers the outline whichever way it has turned.
        CGFloat side = hypot(size.width, size.height);
        colors.bounds = CGRectMake(0, 0, side, side);
        colors.position = CGPointMake(size.width / 2, size.height / 2);
        CAShapeLayer *outline = (CAShapeLayer *)ring.mask;
        outline.frame = bounds;
        CGRect line = CGRectInset(bounds, kFridayRing / 2, kFridayRing / 2);
        outline.path = [UIBezierPath bezierPathWithRoundedRect:line cornerRadius:line.size.height / 2].CGPath;
        [CATransaction commit];
    }
    if (sg_fridayTurnsOn) keepRingTurning(ring, holder);
    else greetWithRing(ring, holder);
}

static CGFloat layoutPill(UIView *header, UIStackView *stack, UIView *face) {
    SGRHomePillButtons *buttons = buttonsIn(header);
    UIView *glass = glassIn(header);
    CGRect faceFrame = face ? facePlace(stack, face) : CGRectZero;
    CGFloat width = face ? kPillHeight / 2 + kPillFaceGap + faceFrame.size.width + kPillPad : kPillHeight;
    BOOL rtl = SGRRightToLeft(header);
    CGFloat maxX = face ? CGRectGetMaxX(faceFrame) + kPillPad : header.bounds.size.width - SGRSideMargin - SGRSideInsets(header).right;
    if (rtl) maxX = (face ? CGRectGetMinX(faceFrame) - kPillPad : SGRSideMargin + SGRSideInsets(header).left) + width;
    CGFloat midY = face ? CGRectGetMidY(faceFrame) : CGRectGetMidY(untransformed(stack)) - kRowLift;
    CGRect pill = CGRectMake(round(maxX - width), round(midY - kPillHeight / 2), width, kPillHeight);
    place(glass, pill);
    place(buttons, pill);
    CGRect filter = CGRectMake(rtl ? width - kPillButton : 0, 0, kPillButton, kPillHeight);
    if (!CGRectEqualToRect(buttons.filter.frame, filter)) buttons.filter.frame = filter;
    UIView *pillGlass = SGRGlassGroupPillInside(glass, face ? @[buttons.filter, face] : @[buttons.filter], &kPillGlassKey, pill.size);
    if (legacyFridayEvidence() && pillGlass)
        SGRDarkenGlass(pillGlass, &kPillDimKey, kPillHeight / 2, SGRBarDim);
    layoutFriday(glass, pill.size);
    return rtl ? CGRectGetMaxX(pill) : CGRectGetMinX(pill);
}

#pragma mark - the page's color

static __weak SGRHomeTintView *sg_tintView;
// The playing song's cover behind the title instead of the first card's (SGRKeyHomePlayingColour), read at launch; only with the Home look.
static BOOL sg_followsPlayer;
static char kFridayImageKey, kFridayColorKey, kMusicCardImageKey, kMusicCardColorKey;
static char kHomeFridayCoverProbeKey;

static void paintTint(SGRHomeTintView *tint, BOOL animated) {
    CAGradientLayer *layer = (CAGradientLayer *)tint.layer;
    BOOL legacy = legacyFridayEvidence();
    UIColor *friday = legacy && tint.superview ? objc_getAssociatedObject(tint.superview, &kFridayColorKey) : nil;
    UIColor *musicCard = legacy && tint.superview ? objc_getAssociatedObject(tint.superview, &kMusicCardColorKey) : nil;
    // The banner may remain on Spotify's Music feed after Friday ends.
    // Its page tint follows the *presence of that banner*, not the calendar:
    // the revolving header rim is independently gated by isFriday().
    UIColor *liveMusic = (friday && musicFilterSelected()) ? selectedMusicAccent() : nil;
    UIColor *playing = sg_followsPlayer ? SGRPlayingColour() : nil;
    UIColor *top = liveMusic ?: (friday ?: (musicCard ?: (playing ?: (sg_pageTint ?: UIColor.blackColor))));
    // Keep the banner background contrast-safe for as long as Spotify keeps
    // New Music Friday on Music, including Saturday and later. No Friday
    // accent leaks onto Home or ordinary Music feeds without this banner.
    if ((liveMusic || friday) && musicFilterSelected())
        top = SGRFieldColorFor(top);
    NSArray *colors = @[(id)top.CGColor, (id)[top colorWithAlphaComponent:0].CGColor];
    if ([layer.colors isEqualToArray:colors]) return;
    if (animated && tint.window) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
        fade.fromValue = layer.colors;
        fade.duration = SGRCrossfade;
        [layer addAnimation:fade forKey:@"colors"];
    }
    layer.colors = colors;
}

static UIColor *selectedMusicAccent(void) {
    if (!sg_stack) return nil;
    __block UIColor *accent = nil;
    SGFirstView(sg_stack, ^BOOL(UIView *view) {
        if (![view.accessibilityIdentifier isEqualToString:@"home-feed-music-chip"]) return NO;
        UIColor *color = view.backgroundColor;
        if (!color && view.layer.backgroundColor)
            color = [UIColor colorWithCGColor:view.layer.backgroundColor];
        CGFloat hue = 0, saturation = 0, brightness = 0, alpha = 0;
        // A neutral/inactive pill must not tint Home or a non-Music feed.
        if ([color getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha] &&
            saturation > 0.16 && brightness > 0.32 && alpha > 0.4)
            accent = color;
        return accent != nil;
    });
    return accent;
}

// Spotify's *unselected* Music chip already contains its branded rim on
// initial Home layout: Home_PillUIKit.PillView > ...StrokeView (CAGradientLayer).
// Do not infer the accent from PillView.backgroundColor: that is #333333
// before Music is selected. Read the existing stroke colors instead, without
// opening Music, triggering the hidden chip, persisting state or inventing a
// constant blue. Prefer a visible chromatic stop over neutral/white stops.
static UIColor *nativeMusicStrokeAccent(void) {
    if (!sg_stack) return nil;
    __block UIColor *best = nil;
    __block CGFloat bestScore = 0;
    SGForEachView(sg_stack, ^(UIView *view) {
        if (![view.accessibilityIdentifier isEqualToString:@"home-feed-music-chip"]) return;
        SGForEachView(view, ^(UIView *part) {
            if (!SGClassNamed(part.class, @"StrokeView")) return;
            if (![part.layer isKindOfClass:CAGradientLayer.class]) return;
            for (id raw in ((CAGradientLayer *)part.layer).colors) {
                CGColorRef cg = (__bridge CGColorRef)raw;
                if (!cg || CFGetTypeID(cg) != CGColorGetTypeID()) continue;
                UIColor *candidate = [UIColor colorWithCGColor:cg];
                CGFloat hue = 0, saturation = 0, brightness = 0, alpha = 0;
                if (![candidate getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha]) continue;
                if (alpha < 0.1 || saturation < 0.14 || brightness < 0.25) continue;
                CGFloat score = saturation * brightness * alpha;
                if (score > bestScore) {
                    bestScore = score;
                    best = candidate;
                }
            }
        });
    });
    return best;
}

static BOOL musicFilterSelected(void) {
    // The visible colored native pill is the authoritative selection state.
    if (selectedMusicAccent()) return YES;
    // Keep support for Spotify variants where PillView really is a control.
    for (UIControl *chip in chips(sg_stack))
        if ([chip.accessibilityIdentifier isEqualToString:@"home-feed-music-chip"])
            return chosen(chip);
    return NO;
}

static void repaintFridayRing(void) {
    UIView *glass = sg_header ? objc_getAssociatedObject(sg_header, &kGlassKey) : nil;
    if (glass && glass.bounds.size.width > 1) layoutFriday(glass, glass.bounds.size);
}

static void watchFridayAway(void) {
    static NSDate *left;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *note) { left = NSDate.date; }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (left && -left.timeIntervalSinceNow >= kFridayAway) sg_fridayTurnDue = YES;
        left = nil;
        repaintFridayRing();
    }];
    [center addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) { repaintFridayRing(); }];
    sg_fridayTurnsOn = SGFlag(SGRKeyHomeFridayRing, NO);
    [center addObserverForName:SGMotionChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        BOOL on = SGFlag(SGRKeyHomeFridayRing, NO);
        if (on == sg_fridayTurnsOn) return;
        sg_fridayTurnsOn = on;
        UIView *glass = sg_header ? objc_getAssociatedObject(sg_header, &kGlassKey) : nil;
        if (glass) stopRing(objc_getAssociatedObject(glass, &kFridayKey));
        repaintFridayRing();
    }];
}

// The cover sampling path is already asynchronous and cached. Prioritize the
// actual Friday logo over a carousel cover; an older async result must never
// replace the accent of a newer image/page.
static void sampleFridayAccent(UIImage *image, NSUInteger priority) {
    // The redesigned Friday rim exists on both iOS 26 and the iOS 18
    // fallback. Artwork-derived Home accents must be available to both.
    BOOL legacy = legacyFridayEvidence();
    if ((!legacy && !refreshFridayAccentDay()) || !image || priority < sg_fridayAccentPriority) return;
    if (sg_fridayAccentImage == image && priority == sg_fridayAccentPriority) return;
    sg_fridayAccentImage = image;
    sg_fridayAccentPriority = priority;
    NSDate *day = sg_fridayAccentDay;
    __weak UIView *evidencePage = sg_fridayPage;
    SGRHomeTintForCover(image, ^(UIColor *color) {
        if (legacy) {
            if (!evidencePage || evidencePage != sg_fridayPage || !evidencePage.window) return;
        } else if (!refreshFridayAccentDay() || ![sg_fridayAccentDay isEqualToDate:day]) return;
        if (sg_fridayAccentImage != image || sg_fridayAccentPriority != priority) return;
        if (!color) {
            // A failed sample is not evidence; let a later feed layout retry.
            sg_fridayAccentImage = nil;
            sg_fridayAccentPriority = 0;
            return;
        }
        sg_fridayAccent = color;
        repaintFridayRing();
    });
}

void SGRHomeSetPageTint(UIColor *color) {
    if (color == sg_pageTint || [color isEqual:sg_pageTint]) return;
    sg_pageTint = color;
    if (sg_tintView) paintTint(sg_tintView, YES);
    if (legacyFridayEvidence() && !sg_fridayAccent) repaintFridayRing();
}

// Music's full-bleed Friday banner isn't a large Top Picks shelf. Without a
// page-specific tint its new HomePageView gets a black-to-transparent layer.
// Use the *existing* async cover-color sampler and keep the result on Music's
// own page: returning to the unfiltered Home must not inherit the banner tint.
void SGRHomeTintFridayBanner(UIView *banner, UIImage *image) {
    if (!SGBelowiOS26() || !SGUseLegacyGlass() || !banner || !image) return;
    UIView *page = banner;
    while (page && ![page.accessibilityIdentifier hasPrefix:@"HomePageView-"]) page = page.superview;
    if (!page) return;
    // The legacy ring is sourced by probeFridayContent on the attached page.
    // A delayed banner callback must not restore evidence from an old filter.
    BOOL sameImage = objc_getAssociatedObject(page, &kFridayImageKey) == image;
    // The current Music pill is still a valid color source after midnight;
    // only the decorative revolving ring follows the day of the week.
    UIColor *nativeAccent = musicFilterSelected() ? selectedMusicAccent() : nil;
    if (sameImage && (!nativeAccent || [nativeAccent isEqual:objc_getAssociatedObject(page, &kFridayColorKey)])) return;
    objc_setAssociatedObject(page, &kFridayImageKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (nativeAccent) {
        // Source of truth: Spotify's current Music filter, which follows NMF.
        objc_setAssociatedObject(page, &kFridayColorKey, nativeAccent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (sg_tintView.superview == page) paintTint(sg_tintView, YES);
        return;
    }
    objc_setAssociatedObject(page, &kFridayColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakPage = page;
    SGRHomeTintForCover(image, ^(UIColor *color) {
        UIView *strongPage = weakPage;
        if (!strongPage || objc_getAssociatedObject(strongPage, &kFridayImageKey) != image || !color) return;
        objc_setAssociatedObject(strongPage, &kFridayColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (sg_tintView.superview == strongPage) paintTint(sg_tintView, YES);
    });
}

// The filter's HomePageView is replaced by Spotify when entering Music; the
// header controller survives. Find the *current* page under this controller,
// not the superview of our last (weak) tint, which belongs to the old filter.
// Restrict the walk to the shallow container/header levels: a Home feed can
// contain thousands of descendants and must never be scanned each layout.
static UIView *homePageNear(UIView *view, NSUInteger depth) {
    if (!view) return nil;
    if ([view.accessibilityIdentifier hasPrefix:@"HomePageView-"]) return view;
    if (!depth) return nil;
    for (UIView *sub in view.subviews) {
        UIView *found = homePageNear(sub, depth - 1);
        if (found) return found;
    }
    return nil;
}

// The Home carousel is nested inside an *outer* visible collection cell.
// Resolve artwork from the actual NMF HomeCard button, not from an immediate
// child of the outer cell (which is just another UICollectionView). The
// button's accessibility label is present even when its Encore title is not.
static BOOL fridayHeadingText(NSString *text) {
    NSString *label = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [label isEqualToString:@"It's New Music Friday!"] ||
           [label isEqualToString:@"It’s New Music Friday!"] ||
           ([label isEqualToString:@"Friday drops picked for you"] &&
            legacyFridayEvidence() && musicFilterSelected());
}

static BOOL fridayHeadingIn(UIView *scope, BOOL *hasHeading) {
    __block BOOL found = NO, any = NO;
    SGForEachView(scope, ^(UIView *part) {
        if (![part.accessibilityIdentifier isEqualToString:@"Components.UI.SectionHeadingHome"] &&
            !SGClassNamed(part.class, @"SectionHeadingHome")) return;
        any = YES;
        if (found) return;
        // The wrapper is often a plain UIView. The heading text belongs to
        // the nested button/Encore label, not to that wrapper's AX label.
        SGForEachView(part, ^(UIView *node) {
            if (fridayHeadingText(node.accessibilityLabel) ||
                ([node isKindOfClass:UILabel.class] && fridayHeadingText(((UILabel *)node).text))) found = YES;
        });
    });
    if (hasHeading) *hasHeading = any;
    return found;
}

static UIImage *fridayHomeCoverIn(UIView *outerCellContent, BOOL *hasCard) {
    __block BOOL found = NO;
    __block UIImage *cover = nil;
    SGFirstView(outerCellContent, ^BOOL(UIView *candidate) {
        if (candidate.hidden || candidate.alpha < 0.01 ||
            ![candidate.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"] ||
            !([candidate.accessibilityLabel isEqualToString:@"New Music Friday"] ||
              [candidate.accessibilityLabel hasPrefix:@"New Music Friday."] ||
              [candidate.accessibilityLabel hasPrefix:@"New Music Friday,"])) return NO;
        found = YES;
        __block CGFloat largest = 0;
        SGForEachView(candidate, ^(UIView *part) {
            if (![part isKindOfClass:UIImageView.class] || part.hidden || part.alpha < 0.01) return;
            UIImageView *imageView = (UIImageView *)part;
            CGFloat area = imageView.bounds.size.width * imageView.bounds.size.height;
            if (imageView.image && area > largest && area >= 72 * 72) {
                largest = area;
                cover = imageView.image;
            }
        });
        return cover != nil;
    });
    if (hasCard) *hasCard = found;
    return cover;
}

// The exact NMF banner identity used by the Legacy page tint. This read-only
// predicate is also valid on native glass, which does not override the banner.
static char kFridayBannerProofKey;
UIImageView *SGRHomeFridayBannerImageIn(UIView *root) {
    if (!SGClassNamed(root.class, @"Discovery_BannerKit.FullBleedBannerElementView")) return nil;
    UIImageView *bannerImage = (UIImageView *)SGFirstView(root, ^BOOL(UIView *part) {
        return [part isKindOfClass:UIImageView.class] && [part.accessibilityLabel isEqualToString:@"New Music Friday"];
    });
    if (bannerImage || !legacyFridayEvidence() || !musicFilterSelected()) return bannerImage;
    __block UIImageView *graphic = nil;
    __block NSString *caption = nil;
    SGForEachView(root, ^(UIView *part) {
        if ([part isKindOfClass:UIImageView.class]) {
            UIImageView *image = (UIImageView *)part;
            if (image.image && image.image.size.height > 0 &&
                image.image.size.width / image.image.size.height > 4 && !graphic) graphic = image;
        }
        if ([part.accessibilityLabel hasPrefix:@"New music from "]) caption = part.accessibilityLabel;
    });
    if (!graphic || !caption) return nil;
    UIView *page = root;
    while (page && ![page.accessibilityIdentifier hasPrefix:@"HomePageView-"]) page = page.superview;
    if (!page.window) return nil;
    // Once the actual named shelf confirmed this image, the unchanged NMF
    // graphic + caption are themselves content evidence. Avoid rewalking the
    // loaded feed on every layout or when that shelf scrolls out of sight.
    NSArray *proof = objc_getAssociatedObject(page, &kFridayBannerProofKey);
    if (proof.count == 2 && proof[0] == graphic.image && [proof[1] isEqual:caption]) return graphic;
    __block BOOL heading = NO, card = NO;
    SGForEachView(page, ^(UIView *part) {
        NSString *label = part.accessibilityLabel;
        if (fridayHeadingText(label) || ([part isKindOfClass:UILabel.class] && fridayHeadingText(((UILabel *)part).text))) heading = YES;
        if ([part.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"] &&
            ([label isEqualToString:@"New Music Friday"] || [label hasPrefix:@"New Music Friday."] ||
             [label hasPrefix:@"New Music Friday,"])) card = YES;
    });
    if (!heading || !card) return nil;
    objc_setAssociatedObject(page, &kFridayBannerProofKey, @[graphic.image, caption], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return graphic;
}

// Scan only the attached feed's visible cells. Never use its generic first
// card (that remains a source for the ordinary Music background only).
static void probeLegacyFridayContent(UIView *page) {
    if (!legacyFridayEvidence() || !page.window) return;
    if (sg_fridayPage != page) {
        clearFridayEvidence();
        sg_fridayPage = page;
        repaintFridayRing();
    }
    BOOL checkedOldPath = NO;
    UIImage *bestImage = nil;
    NSUInteger bestPriority = 0;
    UICollectionView *bestCollection = nil;
    NSIndexPath *bestPath = nil;
    NSIndexPath *bestHeadingPath = nil;
    for (UIView *sub in page.subviews) {
        if (![sub isKindOfClass:UICollectionView.class]) continue;
        UICollectionView *collection = (UICollectionView *)sub;
        NSArray<UICollectionViewCell *> *cells = [collection.visibleCells sortedArrayUsingComparator:^NSComparisonResult(UICollectionViewCell *a, UICollectionViewCell *b) {
            NSIndexPath *left = [collection indexPathForCell:a], *right = [collection indexPathForCell:b];
            return left && right ? [left compare:right] : NSOrderedSame;
        }];
        NSIndexPath *headingPath = nil;
        for (UICollectionViewCell *cell in cells) {
            if (cell.hidden || cell.contentView.hidden) continue;
            NSIndexPath *path = [collection indexPathForCell:cell];
            BOOL hasHeading = NO;
            BOOL fridayHeading = fridayHeadingIn(cell.contentView, &hasHeading);
            if (hasHeading) headingPath = fridayHeading ? path : nil;
            // Some feed layouts give the heading and carousel adjacent
            // outer cells. Do not carry it to another section or across a gap.
            BOOL adjacent = path && headingPath && path.section == headingPath.section &&
                            path.item == headingPath.item + 1;
            UIView *root = cell.contentView.subviews.firstObject.subviews.firstObject;
            UIImageView *bannerView = SGRHomeFridayBannerImageIn(root);
            UIImage *banner = bannerView.image;
            BOOL old = collection == sg_fridayCollection && [path isEqual:sg_fridayPath];
            // An offscreen item is not proof of removal. Only invalidate
            // a previously confirmed slot when it is actually inspected.
            BOOL hasCard = NO;
            UIImage *cover = fridayHomeCoverIn(cell.contentView, &hasCard);
            if (old && !(sg_fridayAccentPriority == 2 ? bannerView != nil : hasCard)) checkedOldPath = YES;
            if (collection == sg_fridayCollection && [path isEqual:sg_fridayHeadingPath] &&
                !fridayHeading) checkedOldPath = YES;
            // A card on its own cannot establish a fresh weekly shelf.
            // It can remain valid when its already-confirmed heading
            // has merely scrolled out of the visible cells.
            if (!fridayHeading && !adjacent) cover = nil;
            NSUInteger priority = banner ? 2 : cover ? 1 : 0;
            if (priority > bestPriority) {
                bestImage = banner ?: cover;
                bestPriority = priority;
                bestCollection = collection;
                bestPath = path;
                bestHeadingPath = banner ? nil : (fridayHeading ? path : headingPath);
            }
        }
    }
    UICollectionView *oldCollection = sg_fridayCollection;
    NSIndexPath *oldPath = sg_fridayPath;
    BOOL oldSlotGone = oldPath && (!oldCollection || ![oldCollection isDescendantOfView:page] ||
        oldPath.section >= oldCollection.numberOfSections ||
        oldPath.item >= [oldCollection numberOfItemsInSection:oldPath.section]);
    if (bestImage) {
        if (sg_fridayAccentPriority > bestPriority || sg_fridayCollection != bestCollection ||
            ![sg_fridayPath isEqual:bestPath]) clearFridayEvidence();
        sg_fridayCollection = bestCollection;
        sg_fridayPath = bestPath;
        sg_fridayHeadingPath = bestHeadingPath;
        sampleFridayAccent(bestImage, bestPriority);
    } else if (checkedOldPath || oldSlotGone) {
        clearFridayEvidence();
        repaintFridayRing();
    }
}

// The gradient at the back of the page's view (HomePageView, which holds the feed), the feed's own black cleared so
// it shows through behind the title and the first shelf; the shelves clear theirs (HomeSections.x).
static void layoutTint(UIView *view) {
    BOOL legacy = legacyFridayEvidence();
    __block UIView *page = legacy ? nil : sg_tintView.superview;
    if (![page isDescendantOfView:view]) page = nil;
    // A Music/Home filter transition can replace HomePageView without laying
    // out the retained Funkis controller again. Never choose the last tint's
    // old superview before resolving the page currently attached to `view`.
    if (legacy) page = homePageNear(view, 10);
    if (!page) SGFirstView(view, ^BOOL(UIView *v) {
        if ([v.accessibilityIdentifier hasPrefix:legacy ? @"HomePageView-" : @"HomePageView"] && (!legacy || v.window)) page = v;
        return page != nil;
    });
    if (!page && sg_tintView.superview && [sg_tintView.superview isDescendantOfView:view]
        && sg_tintView.superview.window == view.window) page = sg_tintView.superview;
    if (!page) return;
    if (legacy) probeLegacyFridayContent(page);
    SGRHomeTintView *tint = objc_getAssociatedObject(page, &kTintKey);
    if (!tint) {
        tint = [SGRHomeTintView new];
        tint.userInteractionEnabled = NO;
        objc_setAssociatedObject(page, &kTintKey, tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (sg_tintView != tint) {
        sg_tintView = tint;
        if (!legacy) paintTint(tint, NO);
    }
    if (tint.superview != page) [page insertSubview:tint atIndex:0];
    if (legacy) paintTint(tint, NO);
    CGRect frame = CGRectMake(0, 0, page.bounds.size.width, kTintHeight);
    if (!CGRectEqualToRect(tint.frame, frame)) tint.frame = frame;
    BOOL bannerVisible = NO;
    __block UIImage *musicCover = nil;
    for (UIView *sub in page.subviews) {
        if (![sub isKindOfClass:UICollectionView.class]) continue;
        if (![sub.backgroundColor isEqual:UIColor.clearColor]) sub.backgroundColor = UIColor.clearColor;
        if (!legacy) continue;
        UICollectionView *collection = (UICollectionView *)sub;
        NSArray<UICollectionViewCell *> *cells = [collection.visibleCells sortedArrayUsingComparator:^NSComparisonResult(UICollectionViewCell *a, UICollectionViewCell *b) {
            return [[collection indexPathForCell:a] compare:[collection indexPathForCell:b]];
        }];
        for (UICollectionViewCell *cell in cells) {
            if (cell.hidden || cell.contentView.hidden) continue;
            UIView *root = cell.contentView.subviews.firstObject.subviews.firstObject;
            if (musicFilterSelected() && !musicCover &&
                !SGClassNamed(root.class, @"Discovery_BannerKit.FullBleedBannerElementView")) {
                SGFirstView(cell.contentView, ^BOOL(UIView *v) {
                    if ([v isKindOfClass:UIImageView.class] &&
                        v.bounds.size.width >= 90 && ((UIImageView *)v).image) musicCover = ((UIImageView *)v).image;
                    return musicCover != nil;
                });
            }
            if (!SGClassNamed(root.class, @"Discovery_BannerKit.FullBleedBannerElementView")
                || cell.hidden || cell.contentView.hidden) continue;
            // Unlike Home shelves, this full-bleed banner is wrapped by an
            // opaque section. Clear only its backgrounds, not the image or
            // artwork, so Music's page-level color can reach the top edge.
            if (musicFilterSelected()) {
                for (UIView *wrapper = root; wrapper && wrapper != collection; wrapper = wrapper.superview) {
                    wrapper.opaque = NO;
                    if (![wrapper.backgroundColor isEqual:UIColor.clearColor])
                        wrapper.backgroundColor = UIColor.clearColor;
                }
            }
            // Identify the actual NMF banner by Spotify's accessibility
            // label, not just its FullBleedBanner class. Count its presence
            // even before artwork arrives: otherwise a delayed UIImage can
            // accidentally clear the Friday tint after the date changes.
            UIImageView *bannerImage = SGRHomeFridayBannerImageIn(root);
            if (!bannerImage) continue;
            bannerVisible = YES;
            if (bannerImage.image) SGRHomeTintFridayBanner(root, bannerImage.image);
            // The selected Music accent can arrive before the image. Paint
            // the existing page tint immediately when the NMF banner exists.
            UIColor *accent = musicFilterSelected() ? selectedMusicAccent() : nil;
            if (accent) {
                objc_setAssociatedObject(page, &kFridayColorKey, accent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                paintTint(tint, YES);
            }
            break;
        }
    }
    // On an ordinary Music day there is no Friday banner. Sample that page's
    // first card instead of borrowing Home's last tint (which can be stale).
    if (legacy && !bannerVisible && musicFilterSelected() && musicCover) {
        if (objc_getAssociatedObject(page, &kMusicCardImageKey) != musicCover) {
            objc_setAssociatedObject(page, &kMusicCardImageKey, musicCover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(page, &kMusicCardColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *weakPage = page;
            SGRHomeTintForCover(musicCover, ^(UIColor *color) {
                UIView *strongPage = weakPage;
                if (!strongPage || !color || objc_getAssociatedObject(strongPage, &kMusicCardImageKey) != musicCover) return;
                objc_setAssociatedObject(strongPage, &kMusicCardColorKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (sg_tintView.superview == strongPage) paintTint(sg_tintView, YES);
            });
        }
        // Filter data may replace the existing page without replacing its
        // identity. Clear its old Friday override only at the top of the feed;
        // scrolling the Friday banner offscreen must never clear its color.
        UIScrollView *feed = nil;
        for (UIView *v in page.subviews) if ([v isKindOfClass:UIScrollView.class]) { feed = (UIScrollView *)v; break; }
        if (feed && feed.contentOffset.y <= -feed.adjustedContentInset.top + 12) {
            objc_setAssociatedObject(page, &kFridayColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        paintTint(tint, YES);
    }
}

// A chip can carry a moving picture (Wrapped's, each December). Rive draws it 60 times a second as long as the chip is in
// the window, whatever its alpha and with the player over it, so among chips that never show it is put to rest.
@protocol SGRRivePlayer
- (void)pause;
@end
@protocol SGRRivePicture
- (id<SGRRivePlayer>)playerDelegate;
- (void)setPaused:(BOOL)paused;   // MTKView's own ticks
@end

static void restChips(void) {
    Class picture = NSClassFromString(@"RiveRuntime.RiveView");
    SGForEachView(sg_stack, ^(UIView *v) {
        if (![v isKindOfClass:picture]) return;
        [((id<SGRRivePicture>)v).playerDelegate pause];
        [(id<SGRRivePicture>)v setPaused:YES];
    });
}

static BOOL findHeader(UIView *view) {
    if (sg_stack && [sg_stack isDescendantOfView:view]) return YES;
    for (UIView *wrapper in view.subviews) {
        UIView *scrim = childNamed(wrapper, @"GradientView");
        if (scrim) sg_scrim = scrim;
    }
    UIView *header = childNamed(childNamed(view, @"HomeHeaderElement"), @"HomeHeaderView");
    for (UIView *sub in header.subviews) {
        if ([sub isKindOfClass:UIStackView.class]) sg_stack = (UIStackView *)sub;
    }
    sg_header = header;
    restChips();
    if (sg_stack) return YES;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"redesign home: header stack not found, header left as Spotify's"); });
    return NO;
}

// The title row scrolls away with the page, as the Music app's large title and avatar do: the title, the glass pill
// and Spotify's avatar rise with what is under them and fade over the title's height, so the page never passes
// under them. Kept in place instead (keepTitle), the page passes under them over a hard edge.
static __weak UIView *sg_face;
static void rise(UIView *part, CGAffineTransform transform, CGFloat alpha) {
    if (!CGAffineTransformEqualToTransform(part.transform, transform)) part.transform = transform;
    if (part.alpha != alpha) part.alpha = alpha;
}

// The pill's glass takes no alpha (SGRGlass.h): it rises with the row, and its material goes off once the row is
// half faded and comes back with it.
static const NSTimeInterval kGlassFade = 0.15;
// When the material's last change ends: until then the glass keeps rising after the row has faded.
static CFTimeInterval sg_glassFadeEnds;
static void riseGlass(UIView *glass, CGAffineTransform transform, CGFloat alpha) {
    if (!glass) return;
    if (!CGAffineTransformEqualToTransform(glass.transform, transform)) glass.transform = transform;
    BOOL shown = alpha > 0.5;
    UIView *shape = objc_getAssociatedObject(glass, &kPillGlassKey);
    if (!shape || shown == sg_glassShown) return;
    sg_glassShown = shown;
    sg_glassFadeEnds = CACurrentMediaTime() + kGlassFade;
    [UIView animateWithDuration:kGlassFade animations:^{ SGRShowGlass(shape, shown); }];
    // Only the glass material uses this 0.5 cutoff. The Friday rim is part of
    // the header artwork and must fade with its title/buttons instead.
}

static void insetFeed(UIScrollView *feed);

static void followScroll(UIScrollView *scroll) {
    insetFeed(scroll);
    UILabel *title = sg_header ? objc_getAssociatedObject(sg_header, &kTitleKey) : nil;
    if (!title || !scroll) return;
    CGFloat scrolled = MAX(0, scroll.contentOffset.y + scroll.adjustedContentInset.top), faded = MAX(1, title.bounds.size.height);
    CGFloat alpha = 1 - MIN(1, scrolled / faded);
    // Past the title's height the row has faded out, so it stops rising there and nothing is written again until it
    // comes back; the glass keeps rising while its material is still going off.
    CGAffineTransform up = CGAffineTransformMakeTranslation(0, -MIN(scrolled, faded));
    BOOL glassFading = CACurrentMediaTime() < sg_glassFadeEnds || (alpha > 0.5) != sg_glassShown;
    rise(title, up, alpha);
    UIView *glass = objc_getAssociatedObject(sg_header, &kGlassKey);
    SGRHomePillButtons *buttons = objc_getAssociatedObject(sg_header, &kButtonsKey);
    BOOL menuOpen = SGRGlassGroupMenuOpen(buttons.filter);
    if (!menuOpen) riseGlass(glass, glassFading ? CGAffineTransformMakeTranslation(0, -scrolled) : up, alpha);
    CALayer *ring = objc_getAssociatedObject(glass, &kFridayKey);
    if (ring && !ring.hidden && !showFridayRingWhileScrolling()) {
        ring.hidden = YES;
        stopRing(ring);
    }
    if (ring && !ring.hidden) {
        // Same exact scroll alpha as the Home title and the filter/avatar
        // buttons. Disable implicit CA fading: scrolling is already sampled
        // per frame; an additional layer animation would lag or finish early.
        if (ring.opacity != (float)alpha) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            ring.opacity = alpha;
            [CATransaction commit];
        }
        if (sg_fridayTurnsOn) keepRingTurning(ring, glass);
        else if (alpha <= 0.01f) stopRing(ring);
    }
    rise(buttons, up, alpha);
    if (!menuOpen && [sg_face isDescendantOfView:sg_header]) rise(sg_face, up, alpha);
}

// The feed: the page's outermost scroll view taller than the pills, found once. Not the tallest: a shelf can grow taller
// than the page, and a shelf's offset never moves the title. Followed by an observer that lives as long as it does.
static char kFollowerKey, kEdgeKey;
static __weak UIScrollView *sg_feed;
static void insetFeed(UIScrollView *feed);
static __weak UIView *sg_pageView;


// A large card's cover may arrive with no new controller layout. Reuse the
// existing cover and heading callbacks instead of starting another timer or
// relying on a later navigation to cause a feed scan. The next main turn also
// lets Spotify finish laying out the supplementary heading and cover together.
static char kFridayEventPendingKey, kFridayEventCardImageKey, kFridayEventHeadingKey;
static BOOL scheduleFridayContentEvent(UIView *source) {
    if (!legacyFridayEvidence() || !SGRHomeLook() || !source.window) return NO;
    UIView *page = source;
    while (page && ![page.accessibilityIdentifier hasPrefix:@"HomePageView-"]) page = page.superview;
    UIView *root = sg_pageView;
    if (!page || !root.window || ![page isDescendantOfView:root]) return NO;
    if (objc_getAssociatedObject(page, &kFridayEventPendingKey)) return YES;
    objc_setAssociatedObject(page, &kFridayEventPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakPage = page;
    __weak UIView *weakRoot = root;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakPage, *host = weakRoot;
        if (!current) return;
        objc_setAssociatedObject(current, &kFridayEventPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!host.window || sg_pageView != host || !current.window ||
            ![current isDescendantOfView:host] || homePageNear(host, 10) != current) return;
        probeLegacyFridayContent(current);
        static char kBannerKey;
        UIView *banner = SGFindRemembered(current, &kBannerKey, ^BOOL(UIView *view) {
            return SGClassNamed(view.class, @"Discovery_BannerKit.FullBleedBannerElementView");
        });
        if (SGRHomeFridayBannerImageIn(banner)) SGRHomeMeasureAgain(banner);
    });
    return YES;
}

void SGRHomeFridayCardChanged(UIView *card, UIImage *image) {
    if (!legacyFridayEvidence() || !card) return;
    NSString *label = card.accessibilityLabel;
    BOOL nmf = [card.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"] &&
        ([label isEqualToString:@"New Music Friday"] || [label hasPrefix:@"New Music Friday."] ||
         [label hasPrefix:@"New Music Friday,"]);
    id previous = objc_getAssociatedObject(card, &kFridayEventCardImageKey);
    id next = nmf ? (image ?: (id)NSNull.null) : nil;
    if (previous == next) return;
    if (scheduleFridayContentEvent(card))
        objc_setAssociatedObject(card, &kFridayEventCardImageKey, next, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void SGRHomeFridayHeadingChanged(UIView *heading) {
    if (!legacyFridayEvidence() || !heading) return;
    BOOL nmf = fridayHeadingText(heading.accessibilityLabel);
    BOOL previous = [objc_getAssociatedObject(heading, &kFridayEventHeadingKey) boolValue];
    if (previous == nmf) return;
    if (scheduleFridayContentEvent(heading))
        objc_setAssociatedObject(heading, &kFridayEventHeadingKey, nmf ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Kept in place (SGRKeyHomeKeepTitle), the row stays and no observer is added: the header instead shapes the feed's
// top edge effect, hard rather than the redesign's soft one (too faint under a large title, as Apple's guidelines
// say of text outside glass), which then darkens the page under the title and the pill as under a navigation bar.
static BOOL keepTitle(void) {
    static int state = -1;
    // Below iOS 26 there is no edge effect to put under it, and the scrim is gone: the title scrolls away there.
    if (state < 0) state = SGRedesignAvailable() && SGHidden(SGRKeyHomeKeepTitle) ? 1 : 0;
    return state == 1;
}

static void shapeEdge(UIScrollView *feed) {
    SGRHardTopEdge(feed);
    if (@available(iOS 26.0, *)) {
        UIView *header = sg_header;
        if (!header) return;
        UIScrollEdgeElementContainerInteraction *edge = objc_getAssociatedObject(header, &kEdgeKey);
        if (!edge) {
            edge = [UIScrollEdgeElementContainerInteraction new];
            edge.edge = UIRectEdgeTop;
            [header addInteraction:edge];
            objc_setAssociatedObject(header, &kEdgeKey, edge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (edge.scrollView != feed) edge.scrollView = feed;
    }
}

static void followFeed(UIScrollView *feed) {
    sg_feed = feed;
    insetFeed(feed);
    if (keepTitle()) {
        shapeEdge(feed);
        return;
    }
    SGRFollowOffset(feed, &kFollowerKey, ^(UIScrollView *scroll) { followScroll(scroll); });
    followScroll(feed);
}

static void follow(UIView *view) {
    __block UIScrollView *feed = sg_feed;
    if (![feed isDescendantOfView:view]) feed = nil;
    if (!feed) SGFirstView(view, ^BOOL(UIView *v) {
        if ([v isKindOfClass:UIScrollView.class] && v.bounds.size.height > 300) feed = (UIScrollView *)v;
        return feed != nil;
    });
    if (feed) followFeed(feed);
}

static void layoutHeader(UIViewController *page);

// The feed under the header. Spotify stacks it below the header (the header element's bottom to the feed's container's
// top, 98pt down on a 414pt phone) in a container that clips, and paints the header black: once the title row had
// scrolled away, the top of the page was an empty black band 98pt tall with the feed cut off under it in a straight
// line. The Music app's page runs under its header to the top of the screen. So, below iOS 26, the container's top is
// tied to the page's own, the header's black goes, and the feed is pushed down inside by what the container rose
// (insetFeed), so nothing moves at rest.
static char kLiftedKey, kExtraKey, kWrittenKey;
// Where the feed's first content stood, from the top of the page, before the container rose: the container's old top
// and the feed's safe area then. Of a page of sg_firstTopSize: turned, or in a window of another size, the header has
// another height.
static CGFloat sg_firstTop;
static CGSize sg_firstTopSize;

// Room between the header's row (the title and the pill) and the first row of cards, which sat right under it.
static const CGFloat kFeedGap = 12;
// From iOS 26 the feed starts at the header row's bottom, 2pt above the first tile. With this much inset the tile
// starts 8pt under the row, where the Library's chips and the Search field do.
static const CGFloat kGlassFeedInset = 6;

// The feed's top inset is Spotify's own plus what keeps its first content at sg_firstTop under the safe area it has
// now. The safe area changes after the container rises (8pt became 56pt, and a lift worked out once left Home 48pt
// low), so it is worked out again on every pass and every scroll; Spotify's own part is what the inset holds less what
// was added last, unless Spotify has set the inset again since (it is no longer the value written here): then all of
// it is Spotify's, as LibraryHeader.x's raiseList reads it.
static void insetFeed(UIScrollView *feed) {
    BOOL glass = !SGBelowiOS26();
    if (!feed || (!glass && sg_firstTop <= 0)) return;
    // Setting the inset makes UIKit move the offset at once, which the follower hears (SGRFollowOffset) and answers
    // with followScroll, so this is entered again before it has finished: that inner pass is left to the outer one.
    static BOOL inside;
    if (inside) return;
    inside = YES;
    // Spotify leaves the top inset at 0 here. A floor rather than a sum, so it cannot be added twice.
    if (glass) {
        UIEdgeInsets inset = feed.contentInset;
        if (inset.top < kGlassFeedInset) {
            BOOL atRest = feed.contentOffset.y <= -feed.adjustedContentInset.top + 1;
            inset.top = kGlassFeedInset;
            feed.contentInset = inset;
            if (atRest) feed.contentOffset = CGPointMake(feed.contentOffset.x, -feed.adjustedContentInset.top);
        }
        inside = NO;
        return;
    }
    // Legacy already restores Spotify's original first-content position.
    // Do not add a second spacer above the first cards.
    CGFloat gap = SGBelowiOS26() && SGUseLegacyGlass() ? 0 : kFeedGap;
    CGFloat extra = MAX(0, sg_firstTop - feed.safeAreaInsets.top) + gap;
    CGFloat added = [objc_getAssociatedObject(feed, &kExtraKey) doubleValue];
    NSNumber *written = objc_getAssociatedObject(feed, &kWrittenKey);
    UIEdgeInsets inset = feed.contentInset;
    BOOL ours = written && fabs(inset.top - written.doubleValue) < 0.5;
    if (!ours) added = 0;
    if (ours && fabs(extra - added) < 0.5) {
        inside = NO;
        return;
    }
    BOOL atRest = feed.contentOffset.y <= -feed.adjustedContentInset.top + 1;
    inset.top += extra - added;
    // What is written is noted before it is written, so that a pass that does run inside the write reads it as ours.
    objc_setAssociatedObject(feed, &kExtraKey, @(extra), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(feed, &kWrittenKey, @(inset.top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    feed.contentInset = inset;
    if (atRest) feed.contentOffset = CGPointMake(feed.contentOffset.x, -feed.adjustedContentInset.top);
    inside = NO;
}

// The header element's black: Spotify paints it again as the page scrolls, after any pass of ours, and on its layer
// rather than through the view's setter, so a hook of the setter left the band there. The repaint hook holds the
// element's fill clear instead (SGRHoldClear).
static void keepHeaderClear(UIView *element) {
    static __weak UIView *held;
    if (held != element) {
        held = element;
        SGRHoldClear(element);
        // And every element of its class, made later: Home builds its header again with the feed and paints the new one
        // black as it makes it, before a pass of the page has found it (the element at y 48, 414x50, #000000@1.00 over
        // the feed as it scrolled, gone once its fill was taken off).
        SGRHoldClearClass(object_getClass(element));
        SGLog(@"redesign home: the header's fill is held clear");
    }
    // The view's own colour as well as its layer's: a view keeps the colour it was given and puts it back on its layer.
    if (element.backgroundColor) element.backgroundColor = nil;
    if (SGIsVisibleColor(element.layer.backgroundColor)) element.layer.backgroundColor = NULL;
}

// Measured again when the page has another size. The container is at the page's top by then, so its old top is read off the
// header's bottom, which Spotify had tied it to; the safe area is left out, as insetFeed takes the feed's own off again.
static void measureFirstTop(UIView *page, UIView *element) {
    if (sg_firstTop <= 0 || CGSizeEqualToSize(sg_firstTopSize, page.bounds.size)) return;
    [page layoutIfNeeded];
    if (CGRectGetHeight(element.frame) < 1) return;   // Spotify has not sized it yet: a later pass measures
    sg_firstTopSize = page.bounds.size;
    sg_firstTop = CGRectGetMaxY(element.frame);
}

static char kFeedLiftConstraintKey, kHomeReflowPendingKey, kHomeReflowTriesKey;
static void liftFeed(UIView *element) {
    // The layout callback can be re-entered while a constraint is activated.
    static BOOL lifting;
    if (lifting || !element) return;
    UIView *page = element.superview;
    if (!SGBelowiOS26() || !page) return;
    if (SGClassNamed(element.class, @"HomeHeaderElement")) keepHeaderClear(element);

    UIView *home = homePageNear(page, 7);
    UIView *container = home;
    while (container && container.superview && container.superview != page) container = container.superview;
    if (!container || container.superview != page) return;
    UIScrollView *feed = nil;
    for (UIView *sub in home.subviews) {
        if ([sub isKindOfClass:UIScrollView.class] && sub.bounds.size.height > 200) {
            feed = (UIScrollView *)sub;
            break;
        }
    }
    if (!feed) return;
    if (feed != sg_feed) sg_feed = feed;

    NSLayoutConstraint *below = nil, *activeTop = nil;
    for (NSLayoutConstraint *c in page.constraints) {
        if (!c.active) continue;
        BOOL forward = c.firstItem == container && c.firstAttribute == NSLayoutAttributeTop;
        BOOL reverse = c.secondItem == container && c.secondAttribute == NSLayoutAttributeTop;
        if (forward && c.secondItem == page && c.secondAttribute == NSLayoutAttributeTop) activeTop = c;
        if (reverse && c.firstItem == page && c.firstAttribute == NSLayoutAttributeTop) activeTop = c;
        if ((forward && c.secondItem == element && c.secondAttribute == NSLayoutAttributeBottom) ||
            (reverse && c.firstItem == element && c.firstAttribute == NSLayoutAttributeBottom)) below = c;
    }
    lifting = YES;
    measureFirstTop(page, element);
    lifting = NO;
    CGFloat top = CGRectGetMinY(container.frame);
    if (activeTop && fabs(top) < 1.0) {
        insetFeed(feed);
        return;
    }
    BOOL atHeaderBottom = top > 20 && fabs(top - CGRectGetMaxY(element.frame)) < 3.0;
    BOOL previouslyLifted = objc_getAssociatedObject(element, &kLiftedKey) != nil ||
                            objc_getAssociatedObject(container, &kFeedLiftConstraintKey) != nil;
    if (!below && !previouslyLifted && !atHeaderBottom) return;
    if (sg_firstTop <= 0) {
        CGFloat before = CGRectGetMinY(container.frame);
        sg_firstTop = before + feed.safeAreaInsets.top;
        sg_firstTopSize = page.bounds.size;
    }
    lifting = YES;
    if (below) below.active = NO;
    if (activeTop) activeTop.active = NO; // stale top constraint, no longer governing the current hosting wrapper
    NSLayoutConstraint *lift = [container.topAnchor constraintEqualToAnchor:page.topAnchor];
    lift.active = YES;
    objc_setAssociatedObject(container, &kFeedLiftConstraintKey, lift, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(element, &kLiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [page layoutIfNeeded];
    if (container.clipsToBounds) container.clipsToBounds = NO;
    insetFeed(feed);
    lifting = NO;
}

// The page's own pass can run before Spotify has sized its header at all (the header's view 0 by 0, its stack still
// a width to the left and centered on the origin: seen on a 440pt phone, with no pass of the page after, which
// left the pill beside the title). While the header has no size, this comes back a little later, for a few seconds
// at most, until it has one.
static const NSUInteger kHeaderWaits = 30;
static const NSTimeInterval kHeaderWait = 0.1;
static void layoutHeaderOnceSized(UIViewController *page, UIView *header) {
    // findHeader answers YES on the stack alone, so the header can be gone while the stack is not.
    if (!header) return;
    if (!CGRectIsEmpty(header.bounds)) {
        // Sized: a later spell without a size gets its waits again.
        if (objc_getAssociatedObject(header, &kWatchKey)) objc_setAssociatedObject(header, &kWatchKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSUInteger waits = [objc_getAssociatedObject(header, &kWatchKey) unsignedIntegerValue];
    if (waits >= kHeaderWaits) return;
    objc_setAssociatedObject(header, &kWatchKey, @(waits + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakPage = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kHeaderWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *strongPage = weakPage;
        if (strongPage) layoutHeader(strongPage);
    });
}

static void layoutHeader(UIViewController *page) {
    UIView *view = page.viewIfLoaded;
    if (!view || !findHeader(view)) return;
    sg_pageView = view;
    if (legacyFilterSelection() && sg_filterSelectionID)
        reconcileLegacyFilterSelection(nativeFilterSelection(chips(sg_stack)));
    UIView *header = sg_header;
    liftFeed(header.superview);
    UIStackView *stack = sg_stack;
    vanish(sg_scrim);
    layoutHeaderOnceSized(page, header);

    UIView *face = nil;
    for (UIView *part in stack.arrangedSubviews) {
        if (SGRIsAvatar(part) && !face) face = part;
        else vanish(part);
    }
    // A face that stopped being the avatar drops the scroll's transform and fade.
    if (sg_face && sg_face != face) rise(sg_face, CGAffineTransformIdentity, 1);
    sg_face = face;
    // Brought back if an earlier pass took it for a pill (vanish). Its alpha is otherwise the scroll's (followScroll).
    if (!face.userInteractionEnabled && face.accessibilityElementsHidden) {
        face.alpha = 1;
        face.userInteractionEnabled = YES;
        face.accessibilityElementsHidden = NO;
    }
    // Against the page's own direction, which puts the avatar, Spotify's first, at the trailing edge.
    BOOL rtl = SGRRightToLeft(header);
    UISemanticContentAttribute turned = rtl ? UISemanticContentAttributeForceLeftToRight : UISemanticContentAttributeForceRightToLeft;
    if (stack.semanticContentAttribute != turned) {
        stack.semanticContentAttribute = turned;
        [stack setNeedsLayout];
    }
    // Spotify keeps the avatar 16pt from the page's edge, by the stack's margin, which on a closed iPhone Duo is under the
    // clock. Its own margins are what stands there and was not set here, so ones Spotify sets later count too.
    static char kOwnKey, kSetKey;
    UIEdgeInsets sides = SGRSideInsets(header);
    CGFloat side = SGRSideways(header) ? 0 : rtl ? sides.left : sides.right;
    // The pill reaches past the avatar in it, and it is the pill that ends at the page's margin.
    if (face && SGRHomeLook()) side += kPillPad;
    NSDirectionalEdgeInsets margins = stack.directionalLayoutMargins;
    NSValue *set = objc_getAssociatedObject(stack, &kSetKey), *own = objc_getAssociatedObject(stack, &kOwnKey);
    if (!set || !NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(set.directionalEdgeInsetsValue, margins)) {
        own = [NSValue valueWithDirectionalEdgeInsets:margins];
        objc_setAssociatedObject(stack, &kOwnKey, own, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSDirectionalEdgeInsets wanted = own.directionalEdgeInsetsValue;
    wanted.leading += side;    // the stack runs against the page here (above)
    wanted.top -= kRowLift;
    wanted.bottom += kRowLift;
    if (!NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(margins, wanted)) {
        stack.directionalLayoutMargins = wanted;
        objc_setAssociatedObject(stack, &kSetKey, [NSValue valueWithDirectionalEdgeInsets:wanted], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [stack layoutIfNeeded];
    // With the Home look off, the avatar stands alone in the stack and the title ends before it; it rises and fades
    // with the title either way.
    CGFloat pillLeading = face ? CGRectGetMinX(facePlace(stack, face)) : header.bounds.size.width - SGRSideMargin - sides.right + SGRGrid;
    if (rtl) pillLeading = face ? CGRectGetMaxX(facePlace(stack, face)) : SGRSideMargin + sides.left - SGRGrid;
    if (SGRHomeLook()) {
        pillLeading = layoutPill(header, stack, face);
        layoutTint(view);
    }

    UILabel *title = titleIn(header);
    NSString *text = tabName();
    if (![title.text isEqualToString:text]) {
        title.text = text;
        title.accessibilityLabel = text;
    }
    UIFont *font = SGRFont(UIFontTextStyleLargeTitle, UIFontWeightBold, UIContentSizeCategoryLarge);
    if (![title.font isEqual:font]) title.font = font;

    CGFloat trailing = pillLeading - SGRGrid;
    CGFloat height = ceil(font.lineHeight);
    CGFloat leading = SGRContentStart(header);
    if (rtl) {
        trailing = header.bounds.size.width - leading;
        leading = pillLeading + SGRGrid;
    }
    sg_stackPlace = untransformed(stack);
    sg_headerWidth = header.bounds.size.width;
    CGRect frame = CGRectMake(leading, round(CGRectGetMidY(sg_stackPlace) - kRowLift - height / 2), MAX(0, trailing - leading), height);
    place(title, frame);
    // Turning an iPad, and opening its player beside the page, size the header after the page's own pass. The title
    // stretches with it, so its pass tells; Spotify watches the header itself, whose class the kit leaves alone.
    __weak UIViewController *weakPage = page;
    SGRWatchLayout(title, ^(UIView *laidOut) {
        UIViewController *shown = weakPage;
        if (!shown || !sg_stack || laidOut.superview != sg_header) return;
        if (!CGRectEqualToRect(untransformed(sg_stack), sg_stackPlace)) layoutHeader(shown);
        // Right to left, the stack gets its new place after the title.
        else if (sg_header.bounds.size.width != sg_headerWidth) {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIViewController *still = weakPage;
                if (still && sg_header.bounds.size.width != sg_headerWidth) layoutHeader(still);
            });
        }
    });
    follow(view);

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"redesign home: header %@, avatar %@ in the stack %@, title %@, scrim %@", NSStringFromCGRect(header.frame),
              face ? NSStringFromCGRect(face.frame) : @"not found", NSStringFromCGRect(stack.frame), NSStringFromCGRect(frame),
              sg_scrim ? @"found" : @"not found");
    });
}

// The feed can come after the header's last pass (its page loads while the header is laid out, a few seconds on
// a slow account), and the page's view has no pass of its own after; a feed that replaces another (a filter) comes
// while the old one is still in the window. The feed's own controller hands it the follower on each of its passes.

static UIImage *fridayBanner(UIView *root) {
    if (!SGClassNamed(root.class, @"Discovery_BannerKit.FullBleedBannerElementView")) return nil;
    __block UIImage *image = nil;
    SGFirstView(root, ^BOOL(UIView *part) {
        if ([part isKindOfClass:UIImageView.class] &&
            [part.accessibilityLabel isEqualToString:@"New Music Friday"]) image = ((UIImageView *)part).image;
        return image != nil;
    });
    return image;
}

static void probeFridayContent(UIView *host) {
    if (!SGRHomeLook() || !host.window || !refreshFridayAccentDay() ||
        (sg_fridayAccent && sg_fridayAccentPriority >= 2)) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - [objc_getAssociatedObject(host, &kHomeFridayCoverProbeKey) doubleValue] < 0.7) return;
    objc_setAssociatedObject(host, &kHomeFridayCoverProbeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *page = homePageNear(host, 10);
    for (UIView *view in page.subviews) {
        if (![view isKindOfClass:UICollectionView.class]) continue;
        UICollectionView *collection = (UICollectionView *)view;
        NSArray<UICollectionViewCell *> *cells = [collection.visibleCells sortedArrayUsingComparator:^NSComparisonResult(UICollectionViewCell *left, UICollectionViewCell *right) {
            return [[collection indexPathForCell:left] compare:[collection indexPathForCell:right]];
        }];
        NSIndexPath *headingPath = nil;
        for (UICollectionViewCell *cell in cells) {
            if (cell.hidden || cell.contentView.hidden) continue;
            NSIndexPath *path = [collection indexPathForCell:cell];
            BOOL hasHeading = NO;
            BOOL fridayHeading = fridayHeadingIn(cell.contentView, &hasHeading);
            if (hasHeading) headingPath = fridayHeading ? path : nil;
            BOOL adjacent = path && headingPath && path.section == headingPath.section &&
                path.item == headingPath.item + 1;
            UIImage *banner = fridayBanner(cell.contentView.subviews.firstObject.subviews.firstObject);
            if (banner) { sampleFridayAccent(banner, 2); return; }
            if (fridayHeading || adjacent) sampleFridayAccent(fridayHomeCoverIn(cell.contentView, NULL), 1);
        }
    }
}

static void scheduleHomeReflowForLoadedPage(UIView *loadedView) {
    UIView *root = sg_pageView;
    UIView *element = sg_header.superview;
    if (!root || !root.window || !element || !loadedView ||
        ![loadedView isDescendantOfView:root] || ![element isDescendantOfView:root]) return;
    if (!legacyFridayEvidence()) return;
    UIView *page = homePageNear(root, 10);
    if (!page.window) return;
    if (SGRHomeLook()) {
        CFTimeInterval now = CACurrentMediaTime();
        NSNumber *last = objc_getAssociatedObject(page, &kHomeFridayCoverProbeKey);
        if (!last || now - last.doubleValue >= 0.7) {
            objc_setAssociatedObject(page, &kHomeFridayCoverProbeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            probeLegacyFridayContent(page);
        }
    }
    UIView *container = page;
    while (container && container.superview && container.superview != element.superview)
        container = container.superview;
    BOOL displaced = container && container.superview == element.superview &&
                     CGRectGetMinY(container.frame) > 2;
    BOOL missingTint = ![objc_getAssociatedObject(page, &kTintKey) isKindOfClass:SGRHomeTintView.class] ||
                       ((UIView *)objc_getAssociatedObject(page, &kTintKey)).superview != page;
    if (!displaced && !missingTint) {
        // The selected pill's accent may arrive after the page's first
        // layout. Its background can change without a new Funkis pass, so
        // refresh the existing gradient on this page's own layout pass.
        SGRHomeTintView *tint = objc_getAssociatedObject(page, &kTintKey);
        if (tint.superview == page && (isFriday() || sg_fridayAccent) && selectedMusicAccent()) {
            paintTint(tint, YES);
            repaintFridayRing();
        }
        objc_setAssociatedObject(page, &kHomeReflowTriesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if ([objc_getAssociatedObject(page, &kHomeReflowTriesKey) integerValue] >= 3 ||
        objc_getAssociatedObject(page, &kHomeReflowPendingKey)) return;
    objc_setAssociatedObject(page, &kHomeReflowPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakPage = page;
    __weak UIView *weakRoot = root;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *current = weakPage, *host = weakRoot;
        if (!current) return;
        objc_setAssociatedObject(current, &kHomeReflowPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!host.window || sg_pageView != host || ![current isDescendantOfView:host]) return;
        NSInteger attempts = [objc_getAssociatedObject(current, &kHomeReflowTriesKey) integerValue];
        objc_setAssociatedObject(current, &kHomeReflowTriesKey, @(attempts + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        liftFeed(sg_header.superview);
        layoutTint(host);
    });
}

static void feedLaidOut(UIViewController *page) {
    UIView *view = page.viewIfLoaded;
    if (!sg_pageView || !view.window || ![view isDescendantOfView:sg_pageView]) return;
    if (legacyFridayEvidence()) scheduleHomeReflowForLoadedPage(view);
    else probeFridayContent(sg_pageView);
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class]) {
            if (sub != sg_feed) followFeed((UIScrollView *)sub);
            break;
        }
    }
}

%hook _TtC16Home_EvoPageImpl33EvoLoadableResourceViewController
- (void)viewDidLayoutSubviews {
    %orig;
    feedLaidOut((UIViewController *)self);
}
%end

// 9.2.10 has a second class for Home's page, with the same methods.
%group HomeIA
%hook _TtC16Home_EvoPageImpl39HomeIAEvoLoadableResourceViewController
- (void)viewDidLayoutSubviews {
    %orig;
    feedLaidOut((UIViewController *)self);
}
%end
%end

// 9.1.90 has no Rive.
%group HomeMovingChips
%hook _TtC11RiveRuntime13RiveViewModel
- (void)playerWithPlayedWithModel:(id)model {
    %orig;
    // Rive reports a start from inside it.
    dispatch_async(dispatch_get_main_queue(), ^{ restChips(); });
}
%end
%end

%hook _TtC19Home_FunkisPageImpl20FunkisViewController
- (void)viewDidLayoutSubviews {
    %orig;
    CFTimeInterval began = SGRHomeProbeBegin();
    layoutHeader((UIViewController *)self);
    SGRHomeProbeEnd(SGRHomeProbeHeader, began);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [((UIViewController *)self).viewIfLoaded setNeedsLayout];
}

- (void)viewSafeAreaInsetsDidChange {
    %orig;
    SGRLayOutAgain(((UIViewController *)self).viewIfLoaded);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (SGFindClass(@"_TtC16Home_EvoPageImpl39HomeIAEvoLoadableResourceViewController")) %init(HomeIA);
    if (objc_getClass("_TtC11RiveRuntime13RiveViewModel")) %init(HomeMovingChips);
    if (SGRHomeLook()) watchFridayAway();
    sg_followsPlayer = SGRHomeLook() && SGHidden(SGRKeyHomePlayingColour);
    if (sg_followsPlayer) {
        [NSNotificationCenter.defaultCenter addObserverForName:SGRPlayingColourDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (sg_tintView) paintTint(sg_tintView, YES);
        }];
    }
    SGRequireClasses(@[
        @"_TtC19Home_FunkisPageImpl20FunkisViewController",
        @"_TtC16Home_EvoPageImpl33EvoLoadableResourceViewController",
        @"_TtC29ListeningActivity_ElementsKit21AdaptiveFaceContainer",
    ]);
}
