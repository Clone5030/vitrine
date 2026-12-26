// Button dropdowns owned by Vitrine. UIKit UIMenu is only the source of commands.
// Geometry, sections, hit testing and submenus do not use _UIContextMenu*.
#import "Redesigned/Kit/SGRGlass.h"
#import <objc/runtime.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <math.h>
#import "Core/SGCore.h"
#import "Core/SGLegacyGlass.h"
#import "Core/SGRuntime.h"
#import "Redesigned/Kit/SGRKit.h"
#import "SGRDropdownController.h"
#import "SGRDropdownDeferred.h"

static const CGFloat kWidth = 250, kRadius = 30, kInset = 10;
static const CGFloat kRow = 42, kSubtitle = 58, kQuick = 93, kQuickSingle = 77, kHeader = 62;
static const CGFloat kSectionGap = 11, kSubmenuSectionGap = 21, kBottomPadding = 10, kSubmenuDrop = 12;
static const CGFloat kPanelMaximum = 520;
static const CGFloat kNonTripleTopPadding = 12;
// A short-menu row still owns its touch, but leave a comfortable side grip
// for a full elastic pan. Stationary taps there retain UIControl handling.
static const CGFloat kDropdownSelectionEdgeGrip = 20;
// One ordinary row is 42pt. At 500pt/s another candidate is already
// imminent in <=84ms, so a new tween would trail the contact.
static const CGFloat kDropdownSelectionFastSpeed = 500;
static const NSTimeInterval kDropdownSelectionSlideTime = 0.065;
// Selection uses a separate, deliberately shallow pose; never feed it into
// the full elastic-pan spring or change the owner of the contact.
static CGAffineTransform dropdownSelectionPose(CGPoint delta, CGSize size, CGPoint anchor) {
    CGFloat dx = delta.x/(70+fabs(delta.x));
    CGFloat dy = delta.y/(70+fabs(delta.y));
    CGFloat sx = 1+0.013*fabs(dx)-0.010*fabs(dy);
    CGFloat sy = 1+0.018*fabs(dy)-0.007*fabs(dx);
    CGFloat tx = 4*dx+(1-sx)*(anchor.x-0.5)*size.width;
    CGFloat ty = 4*dy+(1-sy)*(anchor.y-0.5)*size.height;
    return CGAffineTransformMake(sx,0,0,sy,MAX(-5,MIN(5,tx)),MAX(-5,MIN(5,ty)));
}
// Lightweight presentation transitions only. The touch-driven iOS 26 morph
// remains a separate task; never replay an open transition on a data refresh.
static const NSTimeInterval kOpenTime = 0.27, kSubmenuTime = 0.23, kDismissTime = 0.20;
// Under Reduce Motion a menu only fades.
static CGAffineTransform dropdownEnteringTransform(void) {
    if (UIAccessibilityIsReduceMotionEnabled()) return CGAffineTransformIdentity;
    return CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92),
                                   CGAffineTransformMakeTranslation(0, 9));
}
static CGAffineTransform dropdownExitingTransform(void) {
    if (UIAccessibilityIsReduceMotionEnabled()) return CGAffineTransformIdentity;
    return CGAffineTransformConcat(CGAffineTransformMakeScale(0.95, 0.95),
                                   CGAffineTransformMakeTranslation(0, 5));
}
// Map the resting panel to the actual button/row in overlay coordinates.
// A corner of the final clamped menu is not the origin of its presentation.
static CGAffineTransform chromeMenuTransform(CGSize size, CGPoint center, CGRect source) {
    if (UIAccessibilityIsReduceMotionEnabled() || size.width <= 0 || size.height <= 0 ||
        source.size.width <= 0 || source.size.height <= 0 ||
        !isfinite(source.origin.x) || !isfinite(source.origin.y) ||
        !isfinite(source.size.width) || !isfinite(source.size.height)) return CGAffineTransformIdentity;
    return CGAffineTransformMake(source.size.width/size.width, 0, 0, source.size.height/size.height,
                                 CGRectGetMidX(source)-center.x, CGRectGetMidY(source)-center.y);
}
static char kOwnedGlassKey;
// The real UIEvent owns the contact, not the UIControl which opened the
// overlay. Scope the down candidate to the synchronous event dispatch.
static __weak UITouch *sg_dropdownOpeningTouch;
// Root and submenu use distinct video-fit geometry profiles.
// Neither is a recovered UIKit spring constant.
static const NSTimeInterval kPlayerMorphOpen = 0.43, kPlayerMorphMore = 0.36;
static const NSTimeInterval kPlayerMorphMoreReturn = 0.34, kPlayerMorphMoreDismiss = 0.32;
// A slow render callback must not skip the rounded preview altogether.
static const NSTimeInterval kPlayerRootMaxStep = 1.0/30.0;
static const CGFloat kDropdownBottomPullLimit = 150.0;
static const CGFloat kDropdownBottomPullGain = 0.95;
static const CGFloat kDropdownBottomGapRadius = 160.0;
static const CGFloat kDropdownBottomPanelPullLimit = 112.0;
static const CGFloat kDropdownBottomPanelRadius = 130.0;
static CGFloat morphMix(CGFloat a, CGFloat b, CGFloat t) { return a + (b-a)*t; }
static CGFloat morphClamp(CGFloat t) { return MAX(0, MIN(1, t)); }
static CGFloat morphSmooth(CGFloat t) { t = morphClamp(t); return t*t*(3-2*t); }
static CGAffineTransform dropdownStackPose(CGSize size, CGFloat offset) {
    CGFloat scale = 1-0.045*morphClamp(offset/8.0);
    return CGAffineTransformMake(scale,0,0,scale,
        (1-scale)*size.width*0.5,-(1-scale)*size.height*0.5);
}
// Vertical pulls share one width response in short and scrolling menus.
// Downward pulls narrow; upward pulls widen. Horizontal pulls are separate.
static CGFloat dropdownVerticalWidthScale(CGFloat dy, CGFloat width, BOOL submenu) {
    // Upward pull at the lower edge widens the sheet slightly. Keep
    // the existing narrowing profile for downward (upper-edge) pulls.
    if (dy < 0) return 1+MIN(0.020, -dy/MAX(1,width)*0.09);
    return 1-MIN(submenu ? 0.042 : 0.050, fabs(dy)/MAX(1,width)*0.27);
}
static CGFloat dropdownUpperPullTranslation(CGFloat sx, CGFloat width, CGFloat anchorX) {
    // Keep the edge facing the originating button fixed while narrowing.
    return (1-sx)*width*(anchorX-0.5);
}
static CGFloat dropdownLowerPullTranslation(CGFloat sx, CGFloat width) {
    // UIView transforms are centred: offset the centre left by half
    // the added width so the right edge stays at its resting x.
    return (1-sx)*width*0.5;
}
// The source face exists only at launch/landing, not during the travelling lens.
static CGFloat dropdownAnchorFaceOpacity(CGFloat phase) {
    return 1-morphSmooth(phase/0.075);
}
// Fast initial expansion with a softly damped tail. Normalized to exactly 1.
// This is a fitted approximation, not a recovered UIKit spring.
static CGFloat morphGeometry(CGFloat t) {
    t = morphClamp(t);
    const CGFloat w = 5.8;
    return (1-(1+w*t)*exp(-w*t))/(1-(1+w)*exp(-w));
}
static const NSUInteger kPlayerMorphMeshSteps = 18;
static const CGFloat kPlayerLaunchEnd = 0.42;
static const CGFloat kPlayerReleaseStart = 0.36;
static CGFloat morphRelease(CGFloat t) {
    return morphGeometry((t-kPlayerReleaseStart)/(1-kPlayerReleaseStart));
}
static CGFloat morphLensRadius(CGSize size, CGFloat lens) {
    CGFloat halfSide = MIN(size.width, size.height) / 2.0;
    return MIN(halfSide, morphMix(kRadius, halfSide, morphClamp(lens)));
}
// One shared landing curve with a broad rise and a longer return. Each
// segment has zero velocity and acceleration at the join and endpoints;
// the lift does not kick in as a short pulse near the last frame.
static CGFloat dropdownLandingEase(CGFloat t) {
    t = morphClamp(t);
    return t*t*t*(10+t*(-15+6*t));
}
static CGFloat dropdownLandingLift(CGFloat t, CGFloat start, CGFloat peak, CGFloat amplitude) {
    if (t <= peak) return amplitude*dropdownLandingEase((t-start)/(peak-start));
    return amplitude*(1-dropdownLandingEase((t-peak)/(1-peak)));
}
static CGRect morphFlightFrame(CGRect a, CGRect b, CGFloat t, CGFloat release) {
    CGFloat launch = morphGeometry(t/kPlayerLaunchEnd);
    // A compact Home-like lens is sized by width, not the row count.
    // Short menus travel farther past their final centre before lifting.
    CGFloat previewW = MAX(a.size.width, b.size.width * 0.94);
    CGFloat previewH = MAX(a.size.height, b.size.width * 0.86);
    CGFloat drop = MAX(66.0, MIN(112.0,
        102.0 - 0.14*(b.size.height-b.size.width)));
    CGFloat px = CGRectGetMidX(b);
    CGFloat direction = CGRectGetMidY(a) > CGRectGetMidY(b) ? -1 : 1;
    CGFloat py = CGRectGetMidY(b) + direction*drop;
    CGFloat cx = morphMix(morphMix(CGRectGetMidX(a), px, launch), CGRectGetMidX(b), release);
    CGFloat cy = morphMix(morphMix(CGRectGetMidY(a), py, launch), CGRectGetMidY(b), release);
    CGFloat w = morphMix(morphMix(a.size.width, previewW, launch), b.size.width, release);
    CGFloat h = morphMix(morphMix(a.size.height, previewH, launch), b.size.height, release);
    // Finish the size/centre approach early enough for a real overshoot
    // of the settled panel, not just a reduction of the downward residual.
    CGFloat settle = dropdownLandingEase((t-0.48)/0.22);
    cx = morphMix(cx, CGRectGetMidX(b), settle);
    cy = morphMix(cy, CGRectGetMidY(b), settle);
    w = morphMix(w, b.size.width, settle);
    h = morphMix(h, b.size.height, settle);
    // Bound the lift near the screen top without shortening its return.
    CGFloat lift = MIN(44.0, MAX(0, CGRectGetMinY(b)+6.0));
    cy -= dropdownLandingLift(t,0.44,0.70,lift);
    return CGRectMake(cx-w/2, cy-h/2, w, h);
}

// Evaluate the opening path backwards, including the overshoot. For an
// interrupted opening, start at its last sampled phase; a small correction
// preserves the exact current frame if layout/anchor moved between samples.
static CGRect dropdownRootReverseFrame(CGRect anchor, CGRect settled,
                                       CGRect current, CGFloat start, CGFloat t) {
    CGFloat phase = start*(1-morphClamp(t));
    CGRect frame = morphFlightFrame(anchor,settled,phase,morphRelease(phase));
    CGRect initial = morphFlightFrame(anchor,settled,start,morphRelease(start));
    CGFloat correction = 1-morphSmooth(t);
    frame.origin.x += (current.origin.x-initial.origin.x)*correction;
    frame.origin.y += (current.origin.y-initial.origin.y)*correction;
    frame.size.width = MAX(1,frame.size.width+(current.size.width-initial.size.width)*correction);
    frame.size.height = MAX(1,frame.size.height+(current.size.height-initial.size.height)*correction);
    return frame;
}
static CGFloat dropdownRootReverseLens(CGFloat initial, CGFloat start, CGFloat t) {
    CGFloat lens = 1-morphRelease(start*(1-morphClamp(t)));
    return morphClamp(lens+(initial-(1-morphRelease(start)))*(1-morphSmooth(t)));
}

static CGRect morphRect(CGRect a, CGRect b, CGFloat t) {
    return CGRectMake(morphMix(a.origin.x,b.origin.x,t), morphMix(a.origin.y,b.origin.y,t),
                      morphMix(a.size.width,b.size.width,t), morphMix(a.size.height,b.size.height,t));
}

// An underdamped, zero-velocity start. Taper the residual to zero so the
// last model update cannot introduce a discontinuity.
static CGFloat dropdownSpringProgress(CGFloat t, CGFloat damping, CGFloat frequency) {
    t = morphClamp(t);
    CGFloat residual = exp(-damping*t)*(cos(frequency*t)+(damping/frequency)*sin(frequency*t));
    return 1-residual*(1-morphSmooth((t-0.82)/0.18));
}
// Slower acceleration, with a visible but small spring tail. The previous
// 8.5 damping reached most of the height in the first few display callbacks.
static CGFloat dropdownSubmenuProgress(CGFloat t) {
    CGFloat g=morphMix(
        morphSmooth(t),
        dropdownSpringProgress(t,4.8,6.0),
        0.45
    );
    // Keep the rebound small without a hard clamp or a velocity jump.
    CGFloat over=MAX(0,g-1);
    return g-over+over/(1+over/0.04);
}
static CGFloat dropdownSubmenuReturnProgress(CGFloat t) {
    // Smooth acceleration and a deliberately soft final landing.
    return 1-pow(1-morphSmooth(t),1.55);
}
static CGRect dropdownSubmenuFrame(CGRect from, CGRect to, CGFloat t) {
    CGFloat g = dropdownSubmenuProgress(t);
    CGRect f = morphRect(from,to,g);
    f = morphRect(f,to,dropdownLandingEase((t-0.48)/0.22));
    // The same early apex and gentle landing for every nested menu.
    CGFloat lift = MIN(6.5, MAX(0, CGRectGetMinY(to)+6.0));
    f.origin.y -= dropdownLandingLift(t,0.44,0.70,lift);
    f.size.width=MAX(1,f.size.width); f.size.height=MAX(1,f.size.height);
    return f;
}
static CGFloat dropdownSubmenuLens(CGFloat t) { return 0.22*(1-morphClamp(dropdownSubmenuProgress(t))); }
static CGRect dropdownCollapseFrame(CGRect from, CGRect to, CGFloat t, BOOL submenu) {
    if (submenu) {
        // Return monotonically to the source row with a decelerating tail.
        // Use the same curve for prepared meshes and live geometry.
        return morphRect(
            from,to,dropdownSubmenuReturnProgress(t)
        );
    }
    // Shared Home-style return: lose the square corners while drawing the
    // glass toward the anchor, then let the compact lens catch up. Do not
    // fly through the oversized opening preview or leave a tiny dark dot.
    CGFloat shrink=morphGeometry(t), travel=morphGeometry(t/0.94);
    CGFloat w=morphMix(from.size.width,to.size.width,shrink);
    CGFloat h=morphMix(from.size.height,to.size.height,morphGeometry(t/0.86));
    CGFloat x=morphMix(CGRectGetMidX(from),CGRectGetMidX(to),travel);
    CGFloat y=morphMix(CGRectGetMidY(from),CGRectGetMidY(to),travel);
    return CGRectMake(x-w/2,y-h/2,w,h);
}
// Parent panels share the front panel's close progress without creating a
// second live glass mesh transition. Scale the already-rendered parent in
// its own coordinate space, including its initial recessed stack pose.
static CGAffineTransform dropdownStackClosingTransform(CGRect pose, CGSize bounds, CGPoint center) {
    return CGAffineTransformMake(pose.size.width/MAX(1,bounds.width),0,0,
                                 pose.size.height/MAX(1,bounds.height),
                                 CGRectGetMidX(pose)-center.x,CGRectGetMidY(pose)-center.y);
}
static CGFloat dropdownStackClosingOpacity(CGFloat t) {
    return 1-morphSmooth((t-0.18)/0.82);
}
static CGFloat dropdownCloseLens(CGFloat initial, CGFloat t, BOOL submenu) {
    return morphMix(initial,submenu ? 0.12 : 1,morphSmooth(t/(submenu ? 1 : 0.55)));
}
// Fixed control panels (not adaptive hosted lists) lose their readable
// content while the live glass rounds up for the reverse root flight.
static BOOL dropdownUsesHostedClose(BOOL popping, BOOL submenu, BOOL hosted,
                                    BOOL adaptive, BOOL root) {
    return !popping && !submenu && hosted && !adaptive && root;
}
static CGFloat dropdownHostedCloseOpacity(CGFloat t) {
    return 1-morphSmooth((t-0.08)/0.42);
}
static NSInteger dropdownHostedCloseBlur(CGFloat t) {
    return (NSInteger)lround(9*morphSmooth(t/0.34));
}
static CGFloat dropdownHostedLens(CGFloat t) {
    CGFloat v = sin(M_PI*morphClamp(t));
    return 0.78*v*v;
}
// Keep blur on the contents, not on the backdrop; failure leaves the live view usable.
static void dropdownContentBlur(CALayer *layer, CGFloat radius) {
    if (!layer || SGRReduceTransparency()) return;
    @try {
        if (!layer.filters.count) {
            id filter = SGFilterOfType(@"gaussianBlur");
            if (!filter) return;
            [filter setValue:@(radius) forKey:@"inputRadius"];
            layer.filters = @[filter];
        } else [layer setValue:@(radius) forKeyPath:@"filters.gaussianBlur.inputRadius"];
    } @catch (__unused NSException *exception) {}
}
BOOL SGRDropdownPerformAction(UIMenuElement *element) {
    if ([element isKindOfClass:UIAction.class]) {
        UIButton *sender = [UIButton buttonWithType:UIButtonTypeCustom];
        [sender addAction:(UIAction *)element forControlEvents:UIControlEventPrimaryActionTriggered];
        [sender sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        return YES;
    }
    if ([element isKindOfClass:UICommand.class]) {
        UICommand *command = (UICommand *)element;
        if (!command.action) return NO;
        return [UIApplication.sharedApplication sendAction:command.action to:nil from:command forEvent:nil];
    }
    return NO;
}

@interface SGRDropdownItem : NSObject
@property (nonatomic, strong) UIMenuElement *element;
@property (nonatomic, strong) UIMenuElement *accessory;
@property (nonatomic) BOOL tile;
@end
@implementation SGRDropdownItem
@end

// Attributes belong to concrete actions/commands, not to the UIMenuElement base class.
// A submenu is a container, so it has no action attributes of its own.
static UIMenuElementAttributes dropdownAttributes(UIMenuElement *element) {
    if ([element isKindOfClass:UIAction.class]) return ((UIAction *)element).attributes;
    if ([element isKindOfClass:UICommand.class]) return ((UICommand *)element).attributes;
    return 0;
}

static BOOL isInline(UIMenu *menu) {
    return (menu.options & UIMenuOptionsDisplayInline) != 0;
}

static BOOL isQuick(UIMenu *menu) {
    return [menu.identifier isEqualToString:@"com.vitrine.systemmenu.quick"] ||
           (menu.preferredElementSize == UIMenuElementSizeMedium && menu.children.count >= 2 && menu.children.count <= 4);
}

static NSArray<NSArray<SGRDropdownItem *> *> *groupsOf(UIMenu *menu) {
    NSMutableArray<NSArray<SGRDropdownItem *> *> *groups = [NSMutableArray array];
    NSMutableArray<SGRDropdownItem *> *plain = [NSMutableArray array];
    for (UIMenuElement *element in menu.children) {
        if ([element isKindOfClass:UIDeferredMenuElement.class] || (dropdownAttributes(element) & UIMenuElementAttributesHidden)) continue;
        if ([element isKindOfClass:UIMenu.class] && isInline((UIMenu *)element)) {
            if (plain.count) { [groups addObject:[plain copy]]; [plain removeAllObjects]; }
            UIMenu *section = (UIMenu *)element;
            if (isQuick(section)) {
                NSMutableArray<SGRDropdownItem *> *tiles = [NSMutableArray array];
                for (UIMenuElement *action in section.children) {
                    if ([action isKindOfClass:UIDeferredMenuElement.class] || (dropdownAttributes(action) & UIMenuElementAttributesHidden)) continue;
                    SGRDropdownItem *item = [SGRDropdownItem new];
                    item.element = action;
                    item.tile = YES;
                    [tiles addObject:item];
                }
                if (tiles.count) [groups addObject:tiles];
            } else {
                NSArray<NSArray<SGRDropdownItem *> *> *children = groupsOf(section);
                [groups addObjectsFromArray:children];
            }
        } else {
            NSString *identifier = [element isKindOfClass:UIAction.class] ? ((UIAction *)element).identifier : nil;
            SGRDropdownItem *prior = plain.lastObject;
            NSString *voice = [prior.element isKindOfClass:UIAction.class] ? ((UIAction *)prior.element).identifier : nil;
            if ([identifier hasPrefix:SGRDropdownDJPreviewPrefix] && [voice hasPrefix:SGRDropdownDJVoicePrefix] &&
                [[identifier substringFromIndex:SGRDropdownDJPreviewPrefix.length] isEqualToString:[voice substringFromIndex:SGRDropdownDJVoicePrefix.length]]) {
                prior.accessory = element;
                continue;
            }
            SGRDropdownItem *item = [SGRDropdownItem new];
            item.element = element;
            [plain addObject:item];
        }
    }
    if (plain.count) [groups addObject:[plain copy]];
    return groups;
}

// One resolution session belongs to one visible panel. The original menu is
// immutable; snapshots expand finished deferred providers without re-opening
// the panel or changing its command handlers. Submenus resolve on demand when
// pushed, not while their parent is displayed.
@interface SGRDropdownResolution : NSObject
@property (nonatomic, strong) UIMenu *source;
@property (nonatomic, strong) NSMutableDictionary<NSValue *, NSArray<UIMenuElement *> *> *results;
@property (nonatomic, strong) NSMutableSet<NSValue *> *requested;
@property (nonatomic, copy) void (^didChange)(UIMenu *snapshot);
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL initialRequestsIssued;
- (BOOL)hasPending;
- (instancetype)initWithMenu:(UIMenu *)menu;
- (UIMenu *)snapshot;
- (void)begin;
- (void)cancel;
@end

@implementation SGRDropdownResolution
- (instancetype)initWithMenu:(UIMenu *)menu {
    if ((self = [super init])) {
        self.source = menu;
        self.results = [NSMutableDictionary dictionary];
        self.requested = [NSMutableSet set];
    }
    return self;
}
- (void)cancel {
    self.cancelled = YES;
    self.didChange = nil;
}
static UIAction *statusAction(NSString *title) {
    UIAction *action = [UIAction actionWithTitle:title image:nil
                                    identifier:@"Vitrine.Dropdown.DeferredStatus"
                                       handler:^(__kindof UIAction *_) {}];
    action.attributes = UIMenuElementAttributesDisabled;
    return action;
}
- (NSArray<UIMenuElement *> *)expanded:(NSArray<UIMenuElement *> *)elements depth:(NSUInteger)depth {
    if (depth > 16) return @[statusAction(SGL(@"Items unavailable"))];
    NSMutableArray<UIMenuElement *> *output = [NSMutableArray array];
    for (UIMenuElement *element in elements) {
        if ([element isKindOfClass:UIDeferredMenuElement.class]) {
            NSArray<UIMenuElement *> *ready = self.results[[NSValue valueWithNonretainedObject:element]];
            if (ready) [output addObjectsFromArray:[self expanded:ready depth:depth + 1]];
            else [output addObject:statusAction(SGL(@"Loading…"))];
        } else if ([element isKindOfClass:UIMenu.class] && isInline((UIMenu *)element)) {
            UIMenu *section = (UIMenu *)element;
            UIMenu *replacement = [section menuByReplacingChildren:[self expanded:section.children depth:depth + 1]];
            replacement.preferredElementSize = section.preferredElementSize;
            [output addObject:replacement];
        } else {
            [output addObject:element];
        }
    }
    return output;
}
- (UIMenu *)snapshot {
    NSArray<UIMenuElement *> *elements = [self expanded:self.source.children depth:0];
    if (!elements.count && self.source.children.count)
        elements = @[statusAction(SGL(@"No actions available"))];
    UIMenu *replacement = [self.source menuByReplacingChildren:elements];
    replacement.preferredElementSize = self.source.preferredElementSize;
    return replacement;
}
- (void)requestElements:(NSArray<UIMenuElement *> *)elements depth:(NSUInteger)depth {
    if (self.cancelled || depth > 16) return;
    for (UIMenuElement *element in elements) {
        if ([element isKindOfClass:UIDeferredMenuElement.class]) {
            NSValue *key = [NSValue valueWithNonretainedObject:element];
            if ([self.requested containsObject:key]) continue;
            [self.requested addObject:key];
            __weak SGRDropdownResolution *weakSelf = self;
            SGRDropdownDeferredRequest((UIDeferredMenuElement *)element, ^(NSArray<UIMenuElement *> *ready) {
                SGRDropdownResolution *strongSelf = weakSelf;
                if (!strongSelf || strongSelf.cancelled) return;
                // A nested deferred provider may be returned by another provider.
                // Resolve it in this same session, without resetting the panel.
                strongSelf.results[key] = ready ?: @[statusAction(SGL(@"Unable to load options"))];
                if (ready) [strongSelf requestElements:ready depth:depth + 1];
                if (strongSelf.didChange) strongSelf.didChange([strongSelf snapshot]);
            });
        } else if ([element isKindOfClass:UIMenu.class] && isInline((UIMenu *)element)) {
            [self requestElements:((UIMenu *)element).children depth:depth + 1];
        }
    }
}
- (BOOL)hasPending {
    // A synchronous provider must not reveal the panel before the complete
    // initial tree has been traversed (more deferred nodes may follow).
    return !self.initialRequestsIssued || self.requested.count > self.results.count;
}
- (void)begin {
    [self requestElements:self.source.children depth:0];
    self.initialRequestsIssued = YES;
}
@end

// Measure labels at the same width and font that the panel actually uses.
// English character counts are not a reliable proxy for the number of lines.
static BOOL isSortDropdownAction(UIMenuElement *element) {
    return [element isKindOfClass:UIAction.class] && [((UIAction *)element).identifier hasPrefix:SGRDropdownSortOption];
}

static BOOL needsWrappedTitle(UIMenuElement *element) {
    NSString *title = element.title;
    if (!title.length) return NO;
    CGFloat maxWidth = 162;
    if ([element isKindOfClass:UIMenu.class]) maxWidth = 152;
    else if ([element isKindOfClass:UIAction.class] && ((UIAction *)element).state == UIMenuElementStateOn && !isSortDropdownAction(element)) maxWidth = 148;
    UIFont *font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    CGRect size = [title boundingRectWithSize:CGSizeMake(maxWidth, CGFLOAT_MAX)
                                     options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                  attributes:@{ NSFontAttributeName: font } context:nil];
    return size.size.height > font.lineHeight * 1.4;
}

static CGFloat rowHeight(UIMenuElement *element) {
    if (element.subtitle.length) return needsWrappedTitle(element) ? 80 : kSubtitle;
    if (needsWrappedTitle(element)) return 64;
    return kRow;
}

// UIKit 26 keeps a single quick action in a 77pt cell, but a row of
// multiple actions has 93pt. The single Share measurement is 77pt on
// the same route where the old fixed 93pt box made our panel 16pt taller.
static CGFloat quickHeight(NSUInteger count) {
    return count == 1 ? kQuickSingle : kQuick;
}

// UIKit 26 leaves 11pt after the quick tile group, 21pt before a
// standalone submenu, and 10pt at the foot. Those gaps are part of the
// menu layout, not padding supplied by a screen-wide overlay.
// Under a submenu's header the groups close up, but for the submenus whose
// groups are choices of different kinds.
static BOOL submenuSkipsSectionGaps(UIMenu *menu) {
    return ![menu.identifier isEqualToString:@"spotifyglass.sleepTimer"];
}

static CGFloat gapBeforeGroup(NSArray<NSArray<SGRDropdownItem *> *> *groups, NSUInteger index, BOOL suppressGaps) {
    if (!index || suppressGaps) return 0;
    NSArray<SGRDropdownItem *> *group = groups[index];
    if (group.count == 1 && [group.firstObject.element isKindOfClass:UIMenu.class])
        return kSubmenuSectionGap;
    return kSectionGap;
}

static CGFloat topPadding(NSArray<NSArray<SGRDropdownItem *> *> *groups, BOOL withHeader) {
    if (withHeader) return 0; // The back/header row provides this spacing.
    NSArray<SGRDropdownItem *> *first = groups.firstObject;
    // The tight top-aligned geometry belongs only to the three-tile layout.
    // Standalone lists and one/two-action groups need breathing room.
    return (first.firstObject.tile && first.count == 3) ? 0 : kNonTripleTopPadding;
}

static CGFloat contentHeight(UIMenu *menu, BOOL withHeader) {
    CGFloat height = withHeader ? kHeader + 10 : 0;
    NSArray<NSArray<SGRDropdownItem *> *> *groups = groupsOf(menu);
    BOOL suppressGaps = withHeader && submenuSkipsSectionGaps(menu);
    height += topPadding(groups, withHeader);
    for (NSUInteger i = 0; i < groups.count; ++i) {
        height += gapBeforeGroup(groups, i, suppressGaps);
        NSArray<SGRDropdownItem *> *group = groups[i];
        if (group.firstObject.tile) height += quickHeight(group.count);
        else for (SGRDropdownItem *item in group) height += rowHeight(item.element);
    }
    return height + kBottomPadding;
}

@interface SGRDropdownPress : UIControl
@property (nonatomic, strong) UIMenuElement *element;
@property (nonatomic, copy) void (^pick)(UIMenuElement *element);
@property (nonatomic, strong) UIView *highlight;
@property (nonatomic) BOOL isTile;
@end
@implementation SGRDropdownPress
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.isAccessibilityElement = YES;
        self.highlight = [UIView new];
        self.highlight.userInteractionEnabled = NO;
        self.highlight.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
        self.highlight.layer.cornerRadius = 15;
        self.highlight.layer.cornerCurve = kCACornerCurveContinuous;
        self.highlight.alpha = 0;
        [self insertSubview:self.highlight atIndex:0];
        [self addTarget:self action:@selector(activate) forControlEvents:UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.highlight.frame = CGRectInset(self.bounds, 2, 2);
    self.highlight.layer.cornerRadius = self.isTile ? 18 : MIN(20, CGRectGetHeight(self.highlight.bounds) / 2);
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.highlight.alpha = highlighted ? 1 : 0;
}
- (void)activate { if (self.enabled && self.pick) self.pick(self.element); }
- (BOOL)accessibilityActivate {
    if (!self.enabled || !self.pick) return NO;
    [self activate];
    return YES;
}
@end

// A row contact in a short menu owns selection from touch-down to UP.
// Do not race a timed long press against the panel's elastic pan.
@interface SGRDropdownRowSelectionRecognizer : UIGestureRecognizer
@property (nonatomic) CGPoint currentLocation;
@property (nonatomic, weak) UITouch *contact;
@end
@implementation SGRDropdownRowSelectionRecognizer
- (void)reset {
    [super reset];
    self.contact = nil;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.contact || touches.count != 1) {
        self.state = self.state == UIGestureRecognizerStatePossible ?
            UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    self.contact = touches.anyObject;
    self.currentLocation = [self.contact locationInView:self.view];
    self.state = UIGestureRecognizerStateBegan;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (!self.contact || ![touches containsObject:self.contact]) return;
    self.currentLocation = [self.contact locationInView:self.view];
    self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (!self.contact || ![touches containsObject:self.contact]) return;
    self.currentLocation = [self.contact locationInView:self.view];
    self.state = UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.state = UIGestureRecognizerStateCancelled;
}
@end

// UIScrollView normally refuses to cancel tracking in a UIControl. A
// stationary row may highlight, but moving it vertically must scroll.
@interface SGRDropdownLegacyScrollView : UIScrollView
@end
@implementation SGRDropdownLegacyScrollView
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    for (UIView *candidate = view; candidate && candidate != self; candidate = candidate.superview) {
        if ([candidate isKindOfClass:SGRDropdownPress.class] ||
            [candidate.accessibilityIdentifier isEqualToString:@"Vitrine.Dropdown.Back"]) return YES;
    }
    return [super touchesShouldCancelInContentView:view];
}
@end

@interface SGRDropdownPanel : UIView <UIGestureRecognizerDelegate, UIScrollViewDelegate>
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *body;
@property (nonatomic, strong) UIView *scrollThumb;
@property (nonatomic) BOOL scrollThumbFadePending;
@property (nonatomic) CFTimeInterval scrollThumbLastActivity;
- (void)showScrollThumbForActivity;
- (void)scheduleScrollThumbFade;
- (void)hideScrollThumbImmediately;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, strong) UIView *header;
@property (nonatomic, strong) UIView *tileGroup;
@property (nonatomic, strong) NSMutableArray<SGRDropdownPress *> *tileButtons;
@property (nonatomic, strong) NSMutableArray<SGRDropdownPress *> *allButtons;
@property (nonatomic, strong) UIPanGestureRecognizer *selectionPan;
@property (nonatomic, strong) UISelectionFeedbackGenerator *selectionFeedback;
@property (nonatomic, weak) SGRDropdownPress *draggedPress;
// The source-button continuation owns one sliding highlight, separate from
// the existing per-row tap and elastic-pan highlights.
@property (nonatomic, weak) SGRDropdownPress *sourcePreviewPress;
@property (nonatomic, strong) UIView *sourcePreviewGlass;
@property (nonatomic, weak) UITouch *sourceContact;
@property (nonatomic, strong) SGRDropdownRowSelectionRecognizer *rowHold;
@property (nonatomic) BOOL rowHoldSelecting;
@property (nonatomic) BOOL selectionTracking;
@property (nonatomic) CGPoint selectionOrigin;
@property (nonatomic) CGPoint selectionLastPoint;
@property (nonatomic) CFTimeInterval selectionLastTime;
@property (nonatomic) BOOL selectionFast;
- (CGPoint)restPointForSelection:(CGPoint)point;
- (void)trackSelectionAtPoint:(CGPoint)point;
- (void)finishSelectionTracking;
- (void)holdAcrossMenu:(SGRDropdownRowSelectionRecognizer *)gesture;
- (BOOL)rowSelectionCanStartAtPoint:(CGPoint)point;
- (SGRDropdownPress *)sourcePressAtPoint:(CGPoint)point;
- (SGRDropdownPress *)sourceRowAtPoint:(CGPoint)point includeDisabled:(BOOL)includeDisabled;
- (void)showSourcePreview:(SGRDropdownPress *)press notify:(BOOL)notify;
@property (nonatomic) CGPoint dragStartOffset;
@property (nonatomic) CGPoint touchStartOffset;
@property (nonatomic) BOOL dragIsScrolling;
@property (nonatomic) BOOL elasticDrag;
@property (nonatomic) BOOL elasticHorizontal;
@property (nonatomic) BOOL elasticEnabled;
@property (nonatomic) BOOL chromeAnimating;
@property (nonatomic) CGPoint elasticAnchor; // normalized point on the originating edge
@property (nonatomic) BOOL elasticReturning;
@property (nonatomic) BOOL scrollEdgeActive;
@property (nonatomic) CGFloat scrollEdgePeak;
// Only the lower edge needs extra space when UIKit clamps the offset.
@property (nonatomic) CGFloat bottomEdgeGap;
// Independent lower-edge finger travel, measured against the clamped offset.
@property (nonatomic) CGFloat bottomFingerPull;
// One release owner for the lower edge, independent of UIKit's offset reset.
@property (nonatomic, strong) CADisplayLink *bottomReturnLink;
@property (nonatomic) CFTimeInterval bottomReturnStart;
@property (nonatomic) CGFloat bottomReturnInitialGap;
@property (nonatomic) CGAffineTransform bottomReturnInitialTransform;
- (void)updateBottomEdgeGap:(CGFloat)edge nativeEdge:(CGFloat)nativeEdge;
- (void)beginBottomEdgeReturn;
- (void)tickBottomEdgeReturn:(CADisplayLink *)link;
- (void)cancelBottomEdgeReturn;
@property (nonatomic) BOOL edgeFingerActive;
@property (nonatomic) CGFloat edgeFingerOffset;
@property (nonatomic) CGFloat edgeFingerLastY;
@property (nonatomic) CGFloat edgeFingerLastOffset;
- (void)observeScrollEdgePan:(UIPanGestureRecognizer *)pan;
- (void)returnClampedScrollEdge;
@property (nonatomic) NSUInteger elasticGeneration;
@property (nonatomic) CGAffineTransform elasticStartTransform;
@property (nonatomic, copy) void (^elasticSettled)(void);
- (BOOL)elasticInteractionActive;
- (void)settleElasticInteraction;
- (void)updateSurfaceLight:(CGPoint)point;
@property (nonatomic, strong) UILongPressGestureRecognizer *surfaceTouch;
@property (nonatomic, strong) CAGradientLayer *touchLight;
@property (nonatomic, strong) UIMenu *menu;
@property (nonatomic, strong) SGRDropdownResolution *resolution;
@property (nonatomic) BOOL isSubmenu;
// Only the Home filter has a compact leading selection indicator on iOS 26.
@property (nonatomic) BOOL homeFilterRoot;
@property (nonatomic) BOOL liveSourceRows;
@property (nonatomic) BOOL morphing;
@property (nonatomic) CGRect submenuSource;
@property (nonatomic) CGRect chromeSource;
@property (nonatomic) CGFloat stackOffset;
@property (nonatomic, weak) UIImageView *headerChevron;
- (void)setStackDisplacement:(CGFloat)offset;
- (void)setSubmenuReveal:(CGFloat)reveal sourceHeight:(CGFloat)sourceHeight;
- (void)setSubmenuReveal:(CGFloat)reveal sourceHeight:(CGFloat)sourceHeight rowOpacity:(CGFloat)rowOpacity;
- (CGFloat)submenuRowsOpacity;
@property (nonatomic) NSInteger morphContentBlurStep;
@property (nonatomic, strong) NSArray *morphContentMeshes;
@property (nonatomic, strong) id morphOriginalContentMesh;
@property (nonatomic) NSInteger morphContentMeshIndex;
@property (nonatomic) NSUInteger morphContentMeshFrames;
@property (nonatomic) BOOL morphRefreshQueued;
@property (nonatomic) CGSize morphFinalSize;
@property (nonatomic) CGFloat morphLensAmount;
@property (nonatomic) BOOL softRootOptics;
@property (nonatomic) BOOL hostedMorphOptics;
@property (nonatomic) NSInteger morphTintStep;
@property (nonatomic, strong) SGLegacyGlassView *morphGlass;
@property (nonatomic, strong) CAShapeLayer *morphEdgeFilm;
@property (nonatomic, strong) UIView *morphOutgoingContent;
@property (nonatomic) BOOL waitingForDeferred;
@property (nonatomic, copy) void (^choose)(UIMenuElement *element);
@property (nonatomic, copy) void (^back)(void);
@property (nonatomic) CGFloat actualHeight;
- (void)configure:(UIMenu *)menu title:(NSString *)title maxHeight:(CGFloat)maximum;
- (void)applyPlayerContentLens:(CGFloat)amount release:(CGFloat)release;
- (void)preparePlayerContentMeshes;
- (void)restorePlayerContentMesh;
- (void)resetElastic;
- (void)highlightPress:(SGRDropdownPress *)press notify:(BOOL)notify;
@end

@implementation SGRDropdownPanel
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = kRadius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = YES;
        self.backgroundColor = UIColor.clearColor;
        self.accessibilityIdentifier = @"Vitrine.Dropdown.Panel";
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        BOOL legacy = SGBelowiOS26();
        self.elasticEnabled = legacy && !UIAccessibilityIsReduceMotionEnabled();
        BOOL legacyScroll = self.elasticEnabled || (legacy && !SGUseLegacyGlass());
        self.scroll = legacyScroll ? [SGRDropdownLegacyScrollView new] : [UIScrollView new];
        self.scroll.showsVerticalScrollIndicator = NO; // scrollThumb is the sole indicator
        self.scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        self.scroll.showsHorizontalScrollIndicator = NO;
        self.scroll.alwaysBounceVertical = NO;
        self.scroll.delaysContentTouches = self.elasticEnabled && SGUseLegacyGlass();
        if (legacyScroll) {
            self.scroll.canCancelContentTouches = YES;
            // Edge overscroll is supplied by the menu panel, not a second
            // independently bouncing scroll transform.
            self.scroll.bounces = YES;
            if (self.elasticEnabled) [self.scroll.panGestureRecognizer addTarget:self
                action:@selector(observeScrollEdgePan:)];
            self.scroll.alwaysBounceHorizontal = NO;
            self.scroll.directionalLockEnabled = YES;
            self.scroll.decelerationRate = UIScrollViewDecelerationRateNormal;
        }
        self.scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        self.scroll.backgroundColor = UIColor.clearColor;
        self.scroll.delegate = self;
        [self addSubview:self.scroll];
        // A single custom indicator, visible only during scroll activity.
        self.scrollThumb = [UIView new];
        self.scrollThumb.alpha = 0;
        self.scrollThumb.backgroundColor = [UIColor colorWithWhite:1 alpha:0.48];
        self.scrollThumb.layer.cornerRadius = 1.5;
        self.scrollThumb.userInteractionEnabled = NO;
        [self addSubview:self.scrollThumb];
        self.body = [UIView new];
        self.body.backgroundColor = UIColor.clearColor;
        [self.scroll addSubview:self.body];
        self.tileButtons = [NSMutableArray array];
        self.allButtons = [NSMutableArray array];
        // Gesture lives on the entire scroll viewport, not just the quick
        // actions strip. Its pan may coexist with a real scrolling gesture.
        self.selectionPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragAcrossMenu:)];
        self.selectionPan.cancelsTouchesInView = YES;
        self.selectionPan.delegate = self;
        if (self.elasticEnabled) {
            [self addGestureRecognizer:self.selectionPan];
            // The initial hit, not the speed of the finger, decides ownership.
            // Short-menu rows select; gutters and scrollable lists retain pan.
            self.rowHold = [[SGRDropdownRowSelectionRecognizer alloc] initWithTarget:self action:@selector(holdAcrossMenu:)];
            self.rowHold.delaysTouchesBegan = NO;
            self.rowHold.delaysTouchesEnded = NO;
            self.rowHold.cancelsTouchesInView = YES;
            self.rowHold.delegate = self;
            [self addGestureRecognizer:self.rowHold];
            [self.selectionPan requireGestureRecognizerToFail:self.rowHold];
            [self.scroll.panGestureRecognizer requireGestureRecognizerToFail:self.rowHold];
            self.surfaceTouch = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(flashSurface:)];
            self.surfaceTouch.minimumPressDuration = 0;
            self.surfaceTouch.allowableMovement = CGFLOAT_MAX;
            self.surfaceTouch.cancelsTouchesInView = NO;
            self.surfaceTouch.delaysTouchesBegan = NO;
            self.surfaceTouch.delaysTouchesEnded = NO;
            self.surfaceTouch.delegate = self;
            [self addGestureRecognizer:self.surfaceTouch];
            if (SGUseLegacyGlass()) {
                self.touchLight = [CAGradientLayer layer];
                self.touchLight.type = kCAGradientLayerRadial;
                self.touchLight.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.155].CGColor,
                                            (id)[UIColor colorWithWhite:1 alpha:0.085].CGColor,
                                            (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
                self.touchLight.locations = @[@0,@0.48,@1];
                self.touchLight.startPoint = CGPointMake(0.5,0.5);
                self.touchLight.endPoint = CGPointMake(1,1);
                self.touchLight.opacity = 0;
                self.touchLight.zPosition = 1000;
                [self.layer addSublayer:self.touchLight];
            }
        } else [self.scroll addGestureRecognizer:self.selectionPan];
        self.selectionFeedback = [UISelectionFeedbackGenerator new];
        self.layer.shadowOpacity = 0;
    }
    return self;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window && (self.bottomReturnLink || self.selectionTracking)) [self resetElastic];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.touchLight) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        // Preserve the local touch centre as bounds change; the large gradient
        // is clipped by the panel instead of squeezed into its bounds.
        CGFloat reach = MAX(205, MAX(self.bounds.size.width,self.bounds.size.height)*0.65);
        self.touchLight.bounds = CGRectMake(0,0,reach*2,reach*2);
        [CATransaction commit];
    }
    CGFloat radius = self.morphing && SGBelowiOS26() ? morphLensRadius(self.bounds.size, self.morphLensAmount) : kRadius;
    if (self.layer.cornerRadius != radius) self.layer.cornerRadius = radius;
    if (SGBelowiOS26() && SGUseLegacyGlass()) {
        UIView *glass = self.morphing && self.morphGlass
            ? self.morphGlass : SGGlassFor(self,&kOwnedGlassKey);
        if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark)
            glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        if (!CGRectEqualToRect(glass.frame,self.bounds)) glass.frame = self.bounds;
        SGShapeGlass(glass,radius,NO);
        CGFloat compact = self.morphing && (!self.isSubmenu || self.hostedMorphOptics)
            ? morphClamp(self.morphLensAmount) : 0;
        SGRStyleLegacyDropdownGlass(glass,radius,compact);
        if (self.morphing) [glass layoutIfNeeded];
    } else {
        UIView *glass = SGRGlassPaneIn(self, &kOwnedGlassKey, radius);
        if (glass) SGRDimSheetGlassTint(glass, [UIColor colorWithWhite:self.isSubmenu ? 0.16 : 0.11
                                alpha:self.isSubmenu ? 0.82 : 0.62]);
    }
    if (SGBelowiOS26() && SGUseLegacyGlass()) {
        // Draw the settled perimeter on the panel itself, above the
        // private backdrop/mesh and scroll content. The glass's own content
        // layer can be clipped or composited away by the legacy renderer.
        CGFloat lens = self.morphing && (!self.isSubmenu || self.hostedMorphOptics)
            ? morphClamp(self.morphLensAmount) : 0;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        CGFloat outline = 1-morphSmooth(lens/0.55);
        if (self.layer.borderWidth != 1.0) self.layer.borderWidth = 1.0;
        // The border is always white, so its alpha alone tells whether it changed.
        CGFloat borderAlpha = 0.22*outline;
        if (CGColorGetAlpha(self.layer.borderColor) != borderAlpha) self.layer.borderColor = [UIColor colorWithWhite:1 alpha:borderAlpha].CGColor;

        if (lens > 0.01) {
            if (!self.morphEdgeFilm) {
                self.morphEdgeFilm = [CAShapeLayer layer];
                self.morphEdgeFilm.name =
                    @"Vitrine.Popup.OpticalPerimeter";
                self.morphEdgeFilm.fillColor =
                    UIColor.clearColor.CGColor;
                self.morphEdgeFilm.lineJoin = kCALineJoinRound;
                self.morphEdgeFilm.zPosition = 99;
                [self.layer addSublayer:self.morphEdgeFilm];
            }

            CAShapeLayer *film = self.morphEdgeFilm;
            CGFloat inset = MIN(
                1.6,
                MIN(self.bounds.size.width,
                    self.bounds.size.height)/4
            );

            film.frame = self.bounds;
            film.path = [UIBezierPath
                bezierPathWithRoundedRect:
                    CGRectInset(film.bounds,inset,inset)
                cornerRadius:MAX(0,radius-inset)].CGPath;

            // Keep a subtle perimeter without stacking a bright corner
            // over the refracted backdrop and existing sheet hairline.
            film.lineWidth = self.softRootOptics ? 1.6 : 2.8;
            film.strokeColor = [UIColor
                colorWithWhite:1 alpha:(self.softRootOptics ? 0.022 : 0.075)*lens].CGColor;
            film.hidden = NO;
            film.opacity = 1;
        } else {
            self.morphEdgeFilm.hidden = YES;
        }

        [CATransaction commit];
    }
    if (SGBelowiOS26() && !SGUseLegacyGlass()) {
        // Match the glass perimeter without a specular layer or glow.
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    }
    if (self.morphing) {
        // Keep the entire destination text layout stable. The moving pane
        // clips it; don't resize the scrolling viewport on every refresh.
        CGFloat dx = self.bounds.size.width-self.morphFinalSize.width;
        CGFloat dy = self.bounds.size.height-self.morphFinalSize.height;
        self.scroll.frame = CGRectMake(dx/2, self.isSubmenu ? 0 : dy/2,
                                       self.morphFinalSize.width, self.morphFinalSize.height);
    } else {
        self.scroll.frame = self.bounds;
        [self updateScrollThumb];
    }
}
// Private CALayer mesh support varies by OS. Probe the actual scroll layer,
// preserve its original state, and keep the existing affine fallback.
- (void)preparePlayerContentMeshes {
    self.morphContentMeshFrames = 0;
    self.morphContentMeshIndex = -1;
    CALayer *layer = self.scroll.layer;
    if (SGRReduceTransparency() || !SGLegacyGlassAvailable() ||
        ![layer respondsToSelector:NSSelectorFromString(@"setMeshTransform:")] ||
        ![layer respondsToSelector:NSSelectorFromString(@"meshTransform")]) return;
    @try {
        self.morphOriginalContentMesh = [layer valueForKey:@"meshTransform"];
        if (self.morphOriginalContentMesh) { self.morphOriginalContentMesh = nil; return; }
        NSMutableArray *meshes = [NSMutableArray arrayWithCapacity:12];
        for (NSUInteger i = 1; i <= 12; i++) {
            id mesh = SGLegacyPlayerContentMesh((CGFloat)i/12);
            if (!mesh) return;
            [meshes addObject:mesh];
        }
        self.morphContentMeshes = [meshes copy];
        // Probe before the animation; setting nil restores the original
        // layer. Successful KVC is not proof of compositor rendering.
        [layer setValue:meshes.lastObject forKey:@"meshTransform"];
        if (![layer valueForKey:@"meshTransform"]) {
            [self restorePlayerContentMesh];
            return;
        }
        [layer setValue:nil forKey:@"meshTransform"];
    } @catch (__unused NSException *exception) {
        [self restorePlayerContentMesh];
    }
}
- (void)restorePlayerContentMesh {
    if (self.morphContentMeshes.count) {
        @try { [self.scroll.layer setValue:self.morphOriginalContentMesh forKey:@"meshTransform"]; }
        @catch (__unused NSException *exception) {}
    }
    self.morphContentMeshes = nil;
    self.morphOriginalContentMesh = nil;
    self.morphContentMeshIndex = -1;
}
// Approximate the refractive displacement of the menu contents with a
// local affine derivative of a smooth radial field. Only individual glyphs
// and labels move; row layout, hit targets and the scroll viewport stay put.
// This is not a per-pixel warp: avoid an extra offscreen mesh/raster pass.
- (void)applyPlayerContentLens:(CGFloat)amount release:(CGFloat)release {
    amount = morphClamp(amount);
    release = morphClamp(release);
    BOOL meshActive = self.morphContentMeshes.count > 0;
    if (meshActive) {
        NSInteger index = (NSInteger)lround(amount*12);
        if (index != self.morphContentMeshIndex) {
            @try {
                id mesh = index > 0 ? self.morphContentMeshes[(NSUInteger)index-1] : self.morphOriginalContentMesh;
                [self.scroll.layer setValue:mesh forKey:@"meshTransform"];
                self.morphContentMeshIndex = index;
            } @catch (__unused NSException *exception) {
                [self restorePlayerContentMesh];
                meshActive = NO;
            }
        }
        if (meshActive && index > 0) self.morphContentMeshFrames++;
    }
    CGFloat hw = MAX(1, self.morphFinalSize.width/2);
    CGFloat hh = MAX(1, self.morphFinalSize.height/2);
    for (SGRDropdownPress *press in self.allButtons) {
        for (UIView *item in press.subviews) {
            if (![item isKindOfClass:UILabel.class] && ![item isKindOfClass:UIImageView.class]) continue;
            // Center is independent of the item's current affine transform.
            CGPoint p = [press convertPoint:item.center toView:self.body];
            CGFloat x = MAX(-1, MIN(1, (p.x-self.scroll.bounds.origin.x-hw)/hw));
            CGFloat y = MAX(-1, MIN(1, (p.y-self.scroll.bounds.origin.y-hh)/hh));
            // Native preview exposes the middle rows first. Suppress the
            // upper and lower glyphs while the rounded rim is still closed;
            // keep a continuous, position-dependent reveal during release.
            CGFloat edge = morphSmooth((fabs(y)-0.36)/0.48);
            CGFloat aperture = morphSmooth((release-0.18)/0.66);
            // The mesh itself carries the outer rows beyond the oval rim.
            // Don't hide them twice: native glyphs briefly bend into view.
            CGFloat opacity = 1-edge*(1-aperture)*(meshActive ? 0.32 : 0.96);
            if (item.alpha != opacity) item.alpha = opacity;
            CGAffineTransform next = CGAffineTransformIdentity;
            if (amount > 0 && !meshActive) {
                CGFloat r2 = x*x+y*y;
                // Bias the field toward the upper/lower edges. Keep the
                // central labels relatively stable while the quick actions
                // and More row stretch past the curved clipping boundary.
                CGFloat kx = 0.10*amount, ky = 0.30*amount;
                next = CGAffineTransformMake(1+kx*(3*x*x+y*y),
                    2*ky*x*y*hh/hw, 2*kx*x*y*hw/hh,
                    1+ky*(x*x+3*y*y), kx*x*r2*hw, ky*y*r2*hh);
            }
            if (!CGAffineTransformEqualToTransform(item.transform, next)) item.transform = next;
        }
    }
}
- (void)observeScrollEdgePan:(UIPanGestureRecognizer *)pan {
    if (self.sourceContact || self.rowHoldSelecting || !self.elasticEnabled || self.morphing ||
        self.scroll.hidden || !self.scroll.scrollEnabled ||
        !self.userInteractionEnabled) return;

    CGPoint movement = [pan translationInView:self.superview];
    CGFloat offset = self.scroll.contentOffset.y;
    CGFloat minimum = -self.scroll.adjustedContentInset.top;
    CGFloat maximum = MAX(minimum,
        self.scroll.contentSize.height -
        self.scroll.bounds.size.height +
        self.scroll.adjustedContentInset.bottom);

    if (pan.state == UIGestureRecognizerStateBegan) {
        // Catch a returning lower edge at its current visual gap. Invert
        // the existing rubber curve so the next finger sample starts there.
        CGFloat caughtGap = self.bottomReturnLink ? self.bottomEdgeGap : 0;
        [self cancelBottomEdgeReturn];
        self.edgeFingerActive = YES;
        self.bottomFingerPull = offset >= maximum-0.5
            ? MIN(kDropdownBottomPullLimit,caughtGap/MAX(0.01,1-caughtGap/kDropdownBottomGapRadius)) : 0;
        self.edgeFingerOffset = 0;
        self.edgeFingerLastY = movement.y;
        self.edgeFingerLastOffset = offset;
        return;
    }

    if (pan.state == UIGestureRecognizerStateChanged) {
        if (!self.edgeFingerActive) return;

        CGFloat dy = movement.y - self.edgeFingerLastY;
        CGFloat previous = self.edgeFingerLastOffset;
        CGFloat consumed = offset - previous;

        self.edgeFingerLastY = movement.y;
        self.edgeFingerLastOffset = offset;

        if (self.elasticDrag && self.elasticHorizontal) return;
        if (fabs(movement.x) > fabs(movement.y)*1.25) return;

        CGFloat nativeEdge = offset -
            MAX(minimum, MIN(maximum, offset));

        // The lower edge must not lose finger travel when UIKit reports a
        // small bounce, clamps the offset, or alternates between the two.
        // Measure only the portion of the gesture not consumed by real
        // list scrolling. Do not enter this branch at the upper edge.
        if (maximum > minimum+0.5 && offset >= maximum-0.5 &&
            (dy < 0 || self.bottomFingerPull > 0 || nativeEdge > 0.05)) {
            CGFloat clampedConsumed = MAX(minimum,MIN(maximum,offset)) -
                                      MAX(minimum,MIN(maximum,previous));
            self.bottomFingerPull = MAX(0,MIN(kDropdownBottomPullLimit,
                self.bottomFingerPull - (dy+clampedConsumed)*kDropdownBottomPullGain));
            self.edgeFingerOffset = 0;
            [self scrollViewDidScroll:self.scroll];
            return;
        }
        self.bottomFingerPull = 0;
        if (fabs(nativeEdge) >= 0.05) {
            self.edgeFingerOffset = 0;
            return;
        }

        // Unconsumed vertical motion at either scroll boundary.
        CGFloat residual = -(dy + consumed)*0.48;

        if (offset >= maximum-0.5) {
            self.edgeFingerOffset = MAX(0, MIN(48,
                self.edgeFingerOffset + residual));
        } else if (offset <= minimum+0.5) {
            self.edgeFingerOffset = MIN(0, MAX(-48,
                self.edgeFingerOffset + residual));
        } else {
            self.edgeFingerOffset = 0;
        }

        // Required even when contentOffset did not change.
        [self scrollViewDidScroll:self.scroll];
        return;
    }

    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {

        // Never reconstruct a released bottom gap from an offset UIKit may
        // already have clamped. Keep the last applied visual state instead.
        if (self.bottomReturnLink || self.bottomEdgeGap > 0) {
            [self beginBottomEdgeReturn];
            return;
        }
        BOOL fallback = fabs(self.edgeFingerOffset) > 0.05;
        CGFloat nativeEdge = offset -
            MAX(minimum, MIN(maximum, offset));
        self.bottomFingerPull = 0;
        self.edgeFingerActive = NO;
        self.edgeFingerOffset = 0;

        if (fallback && fabs(nativeEdge) < 0.05)
            [self returnClampedScrollEdge];
        else
            [self scrollViewDidScroll:self.scroll];
    }
}

- (void)updateBottomEdgeGap:(CGFloat)edge nativeEdge:(CGFloat)nativeEdge {
    CGFloat nativeGap = MAX(0,nativeEdge);
    CGFloat gap = edge > 0.05 ? MAX(nativeGap,edge/(1+edge/kDropdownBottomGapRadius)) : 0;
    if (gap == 0 && self.bottomEdgeGap == 0 &&
        CATransform3DIsIdentity(self.body.layer.sublayerTransform)) return;
    self.bottomEdgeGap = gap;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.body.layer.sublayerTransform = CATransform3DMakeTranslation(0,-MAX(0,gap-nativeGap),0);
    [self updateScrollThumb];
    [CATransaction commit];
}
- (void)cancelBottomEdgeReturn {
    [self.bottomReturnLink invalidate];
    self.bottomReturnLink = nil;
}
- (void)beginBottomEdgeReturn {
    if (self.bottomReturnLink || self.bottomEdgeGap <= 0) return;
    self.bottomReturnInitialGap = self.bottomEdgeGap;
    self.bottomReturnInitialTransform = self.transform;
    self.bottomReturnStart = CACurrentMediaTime();
    self.edgeFingerActive = NO;
    self.edgeFingerOffset = 0;
    self.bottomFingerPull = 0;
    self.scrollEdgeActive = YES;
    self.elasticGeneration++;
    self.elasticReturning = NO;
    [self.layer removeAnimationForKey:@"Vitrine.ElasticReturn"];
    self.bottomReturnLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tickBottomEdgeReturn:)];
    [self.bottomReturnLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self showScrollThumbForActivity];
    // Apply compensation in the same callback that saw the clamp, not on
    // the next display frame (which would expose the jump).
    [self tickBottomEdgeReturn:self.bottomReturnLink];
}
- (void)tickBottomEdgeReturn:(CADisplayLink *)link {
    if (!link || link != self.bottomReturnLink) return;
    if (!self.window || self.morphing || !self.scroll.scrollEnabled) {
        [self resetElastic];
        return;
    }
    CGFloat minimum = -self.scroll.adjustedContentInset.top;
    CGFloat maximum = MAX(minimum,self.scroll.contentSize.height-
        self.scroll.bounds.size.height+self.scroll.adjustedContentInset.bottom);
    CGFloat nativeGap = MAX(0,self.scroll.contentOffset.y-maximum);
    CGFloat t = morphClamp((CACurrentMediaTime()-self.bottomReturnStart)/0.30);
    CGFloat q = 1-morphSmooth(t);
    CGFloat gap = self.bottomReturnInitialGap*q;
    CGAffineTransform a = self.bottomReturnInitialTransform;
    self.bottomEdgeGap = gap;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    // The total visible row displacement is nativeGap - translation.
    // Signed compensation also covers a native spring lagging behind us.
    // A one-frame native offset reset cannot erase the remaining visual gap.
    self.body.layer.sublayerTransform = CATransform3DMakeTranslation(0,nativeGap-gap,0);
    self.transform = CGAffineTransformMake(1+(a.a-1)*q,a.b*q,a.c*q,
        1+(a.d-1)*q,a.tx*q,a.ty*q);
    [self updateScrollThumb];
    [CATransaction commit];
    BOOL nativeIdle = !self.scroll.tracking && !self.scroll.dragging && !self.scroll.decelerating;
    if (t >= 1 && (nativeGap <= 0.05 || nativeIdle)) {
        [self cancelBottomEdgeReturn];
        self.bottomEdgeGap = 0;
        self.scrollEdgeActive = NO;
        self.scrollEdgePeak = 0;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        // If UIKit leaves a stationary out-of-range offset, normalize only
        // that residual. The compensating transform already displays the
        // boundary, so removing both together cannot move the visible rows.
        if (nativeGap > 0.05 && nativeIdle)
            [self.scroll setContentOffset:CGPointMake(self.scroll.contentOffset.x,maximum) animated:NO];
        self.body.layer.sublayerTransform = CATransform3DIdentity;
        self.transform = CGAffineTransformIdentity;
        [self updateScrollThumb];
        [CATransaction commit];
        self.scrollThumbLastActivity = CACurrentMediaTime();
        [self scheduleScrollThumbFade];
        [self settleElasticInteraction];
    }
}
- (void)returnClampedScrollEdge {
    if (self.bottomReturnLink || self.bottomEdgeGap > 0) {
        [self beginBottomEdgeReturn];
        return;
    }
    self.scrollEdgeActive = NO;
    self.scrollEdgePeak = 0;

    CGAffineTransform initial = self.transform;
    if (CGAffineTransformIsIdentity(initial)) {
        [self settleElasticInteraction];
        return;
    }

    NSUInteger generation = ++self.elasticGeneration;
    self.elasticReturning = YES;

    NSMutableArray *values = [NSMutableArray arrayWithCapacity:61];

    for (NSUInteger i=0; i<=60; i++) {
        CGFloat t = (CGFloat)i/60;
        CGFloat q = 1-dropdownSpringProgress(t,5.8,8.0);

        CGAffineTransform v = CGAffineTransformMake(
            1+(initial.a-1)*q, 0,
            0, 1+(initial.d-1)*q,
            initial.tx*q, initial.ty*q
        );

        [values addObject:
            [NSValue valueWithCATransform3D:
                CATransform3DMakeAffineTransform(v)]];
    }

    CAKeyframeAnimation *spring =
        [CAKeyframeAnimation animationWithKeyPath:@"transform"];

    spring.values = values;
    spring.duration = 0.68;
    spring.calculationMode = kCAAnimationLinear;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.transform = CGAffineTransformIdentity;
    [self.layer addAnimation:spring forKey:@"Vitrine.ElasticReturn"];
    [CATransaction commit];


    __weak SGRDropdownPanel *weakSelf = self;

    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW,
                      (int64_t)(0.69*NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            SGRDropdownPanel *live = weakSelf;
            if (!live || live.elasticGeneration != generation) return;
            live.elasticReturning = NO;
            [live settleElasticInteraction];
        }
    );
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.scroll) return;
    [self updateScrollThumb];
    if (scrollView.dragging || scrollView.decelerating || self.edgeFingerActive)
        [self showScrollThumbForActivity];

    if (self.sourceContact || self.rowHoldSelecting || !self.elasticEnabled || self.morphing ||
        scrollView.hidden || !scrollView.scrollEnabled) return;

    // Preserve the independent horizontal surface gesture.
    if (self.elasticDrag && self.elasticHorizontal) return;

    if (self.bottomReturnLink) {
        [self tickBottomEdgeReturn:self.bottomReturnLink];
        return;
    }
    UIGestureRecognizerState releaseState = scrollView.panGestureRecognizer.state;
    if (self.bottomEdgeGap > 0 &&
        (releaseState == UIGestureRecognizerStateEnded ||
         releaseState == UIGestureRecognizerStateCancelled ||
         releaseState == UIGestureRecognizerStateFailed ||
         (!scrollView.dragging && !scrollView.tracking && !self.edgeFingerActive))) {
        [self beginBottomEdgeReturn];
        return;
    }

    CGFloat minimum = -scrollView.adjustedContentInset.top;
    CGFloat maximum = MAX(minimum,
        scrollView.contentSize.height -
        scrollView.bounds.size.height +
        scrollView.adjustedContentInset.bottom);

    CGFloat offset = scrollView.contentOffset.y;
    CGFloat nativeEdge = offset - MAX(minimum, MIN(maximum, offset));
    CGFloat edge = nativeEdge;

    // Native rubber-banding remains the primary source of motion.
    // Supply finger displacement only when UIKit clamps the offset.
    if (fabs(edge) >= 0.05) {
        self.edgeFingerOffset = 0;
    } else if (self.edgeFingerActive) {
        BOOL atTop = offset <= minimum + 0.5;
        BOOL atBottom = offset >= maximum - 0.5;

        if ((atTop && self.edgeFingerOffset < 0) ||
            (atBottom && self.edgeFingerOffset > 0))
            edge = self.edgeFingerOffset;
        else
            self.edgeFingerOffset = 0;
    }

    if (self.edgeFingerActive && offset >= maximum-0.5 &&
        maximum > minimum+0.5 && self.bottomFingerPull > 0.05) {
        // Use the stronger of native bounce and residual finger travel.
        // Rows may travel farther; the panel response is capped separately.
        edge = MAX(edge,self.bottomFingerPull);
    }
    CGFloat lowerEdge = edge > 0.05 ? MAX(edge,self.bottomFingerPull) : 0;
    if (lowerEdge > 0.05) {
        [self updateBottomEdgeGap:lowerEdge nativeEdge:nativeEdge];
    } else if (self.bottomEdgeGap > 0) {
        if (edge >= 0 && !self.edgeFingerActive && !scrollView.dragging) {
            [self beginBottomEdgeReturn];
            return;
        }
        [self updateBottomEdgeGap:0 nativeEdge:0];
    }

    UIGestureRecognizerState panState =
        scrollView.panGestureRecognizer.state;

    if (scrollView.dragging &&
        (panState == UIGestureRecognizerStateBegan ||
         panState == UIGestureRecognizerStateChanged)) {
        [self updateSurfaceLight:
            [scrollView.panGestureRecognizer locationInView:self]];
    }

    if (fabs(edge) < 0.05) {
        if (self.scrollEdgeActive) {
            self.scrollEdgeActive = NO;
            self.scrollEdgePeak = 0;

            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.transform = CGAffineTransformIdentity;
            [CATransaction commit];

            __weak SGRDropdownPanel *weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf settleElasticInteraction];
            });
        }
        return;
    }

    // Native rubber-banding supplies displacement and release velocity.
    // Do not create a second spring for the same vertical gesture.
    if (!self.scrollEdgeActive) {
        self.scrollEdgeActive = YES;
        self.scrollEdgePeak = 0;
        if (self.elasticReturning) {
            self.elasticGeneration++;
            self.elasticReturning = NO;
            [self.layer removeAnimationForKey:@"Vitrine.ElasticReturn"];
        }
    }

    CGFloat panelEdge = edge > 0
        ? MAX(nativeEdge,MIN(edge,kDropdownBottomPanelPullLimit)) : edge;
    CGFloat dy = panelEdge > 0
        ? -panelEdge/(1+panelEdge/kDropdownBottomPanelRadius)
        : -0.85*edge/(1+fabs(edge)/90.0);
    CGFloat width = MAX(1, self.bounds.size.width);
    CGFloat height = MAX(1, self.bounds.size.height);

    CGFloat sx = dropdownVerticalWidthScale(dy,width,self.isSubmenu);

    CGFloat sy = 1.0 + MIN(
        self.isSubmenu ? 0.038 : 0.050,
        fabs(dy)/height * 0.36
    );

    CGFloat py = (self.elasticAnchor.y - 0.5)*height;

    CGFloat tx = dy < 0 ? dropdownLowerPullTranslation(sx,width)
                         : dropdownUpperPullTranslation(sx,width,self.elasticAnchor.x);
    CGFloat ty = (1-sy)*py +
                 dy*(self.isSubmenu ? 0.62 : 0.40);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.transform = CGAffineTransformMake(
        sx, 0, 0, sy, tx, ty
    );
    [CATransaction commit];

    if (fabs(edge) > self.scrollEdgePeak + 2) {
        self.scrollEdgePeak = fabs(edge);
    }
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView != self.scroll) return;
    [self updateScrollThumb];
    [self showScrollThumbForActivity];
    if (!self.elasticEnabled) return;
    [self highlightPress:nil notify:NO];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (scrollView != self.scroll) return;
    if (!self.scrollThumb.hidden && self.scrollThumb.alpha > 0) {
        self.scrollThumbLastActivity = CACurrentMediaTime();
        [self scheduleScrollThumbFade];
    }
    if (!self.elasticEnabled) return;
    if (self.bottomEdgeGap > 0) [self beginBottomEdgeReturn];
    if (self.touchLight) {
        CGFloat light = ((CALayer *)self.touchLight.presentationLayer
                         ?: self.touchLight).opacity;
        [self.touchLight removeAnimationForKey:@"Vitrine.TouchLight"];

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.touchLight.opacity = 0;
        [CATransaction commit];

        CABasicAnimation *fade =
            [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(light);
        fade.toValue = @0;
        fade.duration = 0.23;
        [self.touchLight addAnimation:fade forKey:@"Vitrine.TouchLight"];
    }

    if (!decelerate) {
        __weak SGRDropdownPanel *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf settleElasticInteraction];
        });
    }
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView != self.scroll) return;
    if (!self.scrollThumb.hidden && self.scrollThumb.alpha > 0) {
        self.scrollThumbLastActivity = CACurrentMediaTime();
        [self scheduleScrollThumbFade];
    }
    if (!self.elasticEnabled) return;
    [self settleElasticInteraction];
}
- (void)hideScrollThumbImmediately {
    [self.scrollThumb.layer removeAnimationForKey:@"Vitrine.ScrollThumbFade"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.scrollThumb.alpha = 0;
    [CATransaction commit];
}
- (void)showScrollThumbForActivity {
    if (self.morphing || self.scrollThumb.hidden || self.scroll.hidden ||
        !self.scroll.scrollEnabled || self.stackOffset > 0.01 ||
        !self.userInteractionEnabled) return;
    self.scrollThumbLastActivity = CACurrentMediaTime();
    [self.scrollThumb.layer removeAnimationForKey:@"Vitrine.ScrollThumbFade"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.scrollThumb.alpha = 1;
    [CATransaction commit];
    [self scheduleScrollThumbFade];
}
- (void)scheduleScrollThumbFade {
    if (self.scrollThumbFadePending) return;
    self.scrollThumbFadePending = YES;
    __weak SGRDropdownPanel *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.30*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SGRDropdownPanel *live = weakSelf;
        if (!live) return;
        live.scrollThumbFadePending = NO;
        if (live.morphing || live.scrollThumb.hidden || live.stackOffset > 0.01 ||
            !live.userInteractionEnabled || live.scroll.hidden || !live.scroll.scrollEnabled) {
            [live hideScrollThumbImmediately];
            return;
        }
        if (live.scrollThumb.alpha <= 0) return;
        // Keep the indicator during finger scrolling, inertia and elastic
        // release. One pending check per panel, not one timer per frame.
        if (live.scroll.dragging || live.scroll.decelerating || live.elasticReturning ||
            live.bottomReturnLink ||
            CACurrentMediaTime()-live.scrollThumbLastActivity < 0.30) {
            [live scheduleScrollThumbFade];
            return;
        }
        CALayer *layer = live.scrollThumb.layer;
        CGFloat opacity = ((CALayer *)layer.presentationLayer ?: layer).opacity;
        [live hideScrollThumbImmediately];
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(opacity);
        fade.toValue = @0;
        fade.duration = 0.22;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [layer addAnimation:fade forKey:@"Vitrine.ScrollThumbFade"];
    });
}
- (void)updateScrollThumb {
    CGFloat visible = CGRectGetHeight(self.scroll.bounds);
    CGFloat total = self.scroll.contentSize.height;
    CGFloat overflow = total - visible;
    self.scrollThumb.hidden = self.scroll.hidden || self.stackOffset > 0.01 ||
        !self.scroll.scrollEnabled || overflow < 1 || visible < 24;
    if (self.scrollThumb.hidden || self.morphing) {
        [self hideScrollThumbImmediately];
        if (self.scrollThumb.hidden) return;
    }
    CGFloat trackTop = 12, trackHeight = MAX(1, visible - 24);
    CGFloat thumbHeight = MIN(trackHeight, MAX(24, trackHeight * visible / MAX(total, 1)));
    CGFloat position = MIN(1, MAX(0, self.scroll.contentOffset.y / MAX(overflow, 1)));
    // Keep the indicator on its normal track. The extra lower row gap
    // must not shorten the thumb from its bottom edge or pull it off the rim.
    self.scrollThumb.frame = CGRectMake(CGRectGetWidth(self.bounds) - 6,
                                      trackTop + position * (trackHeight - thumbHeight),
                                      3, thumbHeight);
}
static UILabel *textLabel(NSString *title, UIFont *font, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = title;
    label.textColor = color;
    label.font = font;
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    return label;
}
- (void)addRow:(SGRDropdownItem *)item at:(CGFloat)y {
    UIMenuElement *element = item.element;
    CGFloat h = rowHeight(element);
    CGFloat accessoryWidth = item.accessory ? 44 : 0;
    SGRDropdownPress *press = [[SGRDropdownPress alloc] initWithFrame:CGRectMake(kInset+accessoryWidth, y, kWidth - 2*kInset-accessoryWidth, h)];
    press.element = element;
    press.pick = self.choose;
    BOOL enabled = !(dropdownAttributes(element) & UIMenuElementAttributesDisabled);
    press.enabled = enabled;
    BOOL sortOption = isSortDropdownAction(element);
    BOOL checkedAction = [element isKindOfClass:UIAction.class] && ((UIAction *)element).state == UIMenuElementStateOn;
    if (self.liveSourceRows || sortOption) {
        if (!enabled) press.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
    }
    if (checkedAction) press.accessibilityTraits |= UIAccessibilityTraitSelected;
    press.accessibilityLabel = element.title;
    if ([element isKindOfClass:UIAction.class] &&
        [((UIAction *)element).identifier isEqualToString:@"Vitrine.Dropdown.DeferredStatus"])
        press.accessibilityIdentifier = @"Vitrine.Dropdown.DeferredStatus";
    if (element.subtitle.length) press.accessibilityValue = element.subtitle;
    UIColor *foreground = (dropdownAttributes(element) & UIMenuElementAttributesDestructive)
        ? [UIColor colorWithRed:1 green:0.36 blue:0.34 alpha:enabled ? 1 : 0.38]
        : [UIColor colorWithWhite:1 alpha:enabled ? 1 : 0.38];
    UIImageView *glyph = [[UIImageView alloc] initWithFrame:CGRectMake(14, (h-24)/2, 24, 24)];
    glyph.image = [element.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    glyph.tintColor = foreground;
    glyph.contentMode = UIViewContentModeScaleAspectFit;
    if (!item.accessory) [press addSubview:glyph];
    // The reference's two-line Speed title is not a single, vertically
    // centred UIKit label. Reserve two lines above its secondary value.
    BOOL tallSubtitle = element.subtitle.length && h >= 79;
    BOOL wrapsTitle = !element.subtitle.length && h > kRow;
    CGFloat labelY = tallSubtitle ? 9 : (element.subtitle.length ? 9 : (wrapsTitle ? 10 : (h-22)/2));
    CGFloat labelHeight = tallSubtitle || wrapsTitle ? 44 : 23;
    BOOL trailingCheck = checkedAction && !self.homeFilterRoot && !sortOption && !item.accessory && !(self.liveSourceRows && !sortOption);
    BOOL trailingChevron = [element isKindOfClass:UIMenu.class] && !item.accessory;
    CGFloat maxRowWidth = trailingCheck ? 148 : (trailingChevron ? 152 : 166);
    CGFloat labelWidth = tallSubtitle ? MIN(144, maxRowWidth) : maxRowWidth;
    UILabel *name = textLabel(element.title, [UIFont systemFontOfSize:17 weight:UIFontWeightRegular], foreground);
    CGFloat labelX = self.liveSourceRows && !sortOption ? 14 : 50;
    if (self.liveSourceRows && !sortOption) labelWidth = 186;
    if (item.accessory) { labelX = 6; labelWidth = MAX(1, press.bounds.size.width-30); }
    name.frame = CGRectMake(labelX, labelY, labelWidth, labelHeight);
    name.numberOfLines = tallSubtitle || wrapsTitle ? 2 : 1;
    [press addSubview:name];
    if (element.subtitle.length) {
        UILabel *detail = textLabel(element.subtitle, [UIFont systemFontOfSize:13], [UIColor colorWithWhite:1 alpha:enabled ? 0.65 : 0.32]);
        detail.frame = CGRectMake(labelX, tallSubtitle ? 54 : 32, item.accessory ? labelWidth : (self.liveSourceRows && !sortOption ? 186 : maxRowWidth), 18);
        detail.numberOfLines = 1;
        [press addSubview:detail];
    }
    if ([element isKindOfClass:UIMenu.class]) {
        UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.forward"]];
        chevron.tintColor = [UIColor colorWithWhite:1 alpha:0.65];
        chevron.contentMode = UIViewContentModeScaleAspectFit;
        chevron.frame = CGRectMake(210, (h-16)/2, 9, 16);
        [press addSubview:chevron];
    } else if ([element isKindOfClass:UIAction.class] && ((UIAction *)element).state == UIMenuElementStateOn) {
        UIImageView *tick;
        if (self.homeFilterRoot || sortOption) {
            // Keep the UIAction state intact (also for accessibility), but
            // match the native Home filter: small check in the leading icon slot.
            UIImageSymbolConfiguration *symbol =
                [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
            tick = [[UIImageView alloc] initWithImage:
                [UIImage systemImageNamed:@"checkmark" withConfiguration:symbol]];
            tick.contentMode = UIViewContentModeCenter; // don't stretch 13pt to 24pt
            tick.frame = CGRectMake(14, (h-22)/2, 24, 22);
        } else {
            tick = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"]];
            tick.frame = CGRectMake(206-accessoryWidth, (h-20)/2, 18, 20);
        }
        tick.tintColor = self.liveSourceRows && !sortOption ? SGRAccent() : UIColor.whiteColor;
        [press addSubview:tick];
    }
    // Independent sibling, not a child of the voice control. Both direct
    // touch and the menu's pan/hold selection use these non-overlapping rects.
    if (item.accessory) {
        SGRDropdownPress *preview = [[SGRDropdownPress alloc] initWithFrame:CGRectMake(kInset,y,accessoryWidth,h)];
        preview.element = item.accessory;
        preview.pick = self.choose;
        preview.enabled = !(dropdownAttributes(item.accessory) & UIMenuElementAttributesDisabled);
        preview.accessibilityLabel = item.accessory.title;
        preview.accessibilityValue = element.title;
        if (!preview.enabled) preview.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
        UIImageView *icon = [[UIImageView alloc] initWithImage:[item.accessory.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
        icon.frame = CGRectMake((accessoryWidth-24)/2,(h-24)/2,24,24);
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.tintColor = [UIColor colorWithWhite:1 alpha:preview.enabled ? 1 : 0.38];
        icon.userInteractionEnabled = NO;
        [preview addSubview:icon];
        [self.body addSubview:preview];
        [self.allButtons addObject:preview];
    }
    [self.body addSubview:press];
    [self.allButtons addObject:press];
}
- (void)addQuick:(NSArray<SGRDropdownItem *> *)items at:(CGFloat)y {
    if (!items.count) return;
    CGFloat height = quickHeight(items.count);
    BOOL single = items.count == 1;
    CGFloat tileWidth = (kWidth - 2*kInset)/items.count;
    UIView *tileGroup = [[UIView alloc] initWithFrame:CGRectMake(kInset, y, kWidth - 2*kInset, height)];
    tileGroup.accessibilityIdentifier = @"Vitrine.Dropdown.QuickActions";
    [self.body addSubview:tileGroup];
    self.tileGroup = tileGroup;
    for (NSUInteger i=0; i<items.count; i++) {
        UIMenuElement *element = items[i].element;
        SGRDropdownPress *press = [[SGRDropdownPress alloc] initWithFrame:CGRectMake(i*tileWidth, single ? 0 : 3,
                                                                                  tileWidth, single ? height : height-6)];
        press.element = element;
        press.pick = self.choose;
        press.accessibilityLabel = element.title;
        press.enabled = !(dropdownAttributes(element) & UIMenuElementAttributesDisabled);
        press.isTile = YES;
        UIImageView *image = [[UIImageView alloc] initWithFrame:CGRectMake((tileWidth-26)/2, single ? 16 : 14, 26, 26)];
        image.image = [element.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        image.tintColor = [UIColor colorWithWhite:1 alpha:press.enabled ? 1 : 0.4];
        image.contentMode = UIViewContentModeScaleAspectFit;
        [press addSubview:image];
        UILabel *title = textLabel(element.title, [UIFont systemFontOfSize:12 weight:UIFontWeightRegular], image.tintColor);
        title.textAlignment = NSTextAlignmentCenter;
        title.numberOfLines = 2;
        title.frame = CGRectMake(1, single ? 44 : 50, tileWidth-2, single ? 19 : 31);
        [press addSubview:title];
        [tileGroup addSubview:press];
        [self.tileButtons addObject:press];
        [self.allButtons addObject:press];
    }
}
- (BOOL)elasticInteractionActive {
    UIGestureRecognizerState state = self.surfaceTouch.state;
    UIGestureRecognizerState panState = self.selectionPan.state;
    UIGestureRecognizerState rowState = self.rowHold.state;
    BOOL rowContact = self.liveSourceRows && (rowState == UIGestureRecognizerStateBegan || rowState == UIGestureRecognizerStateChanged);
    return self.chromeAnimating || rowContact || self.rowHoldSelecting || self.selectionTracking || self.bottomReturnLink || self.scrollEdgeActive || self.elasticDrag || self.elasticReturning || state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged ||
        (self.elasticEnabled && (panState == UIGestureRecognizerStateBegan || panState == UIGestureRecognizerStateChanged ||
         self.scroll.tracking || self.scroll.dragging || self.scroll.decelerating));
}
- (void)settleElasticInteraction {
    if (![self elasticInteractionActive] && self.elasticSettled) self.elasticSettled();
}
- (void)updateSurfaceLight:(CGPoint)point {
    if (!self.touchLight) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.touchLight.position = point;
    self.touchLight.opacity = 1;
    [CATransaction commit];
}
- (void)flashSurface:(UILongPressGestureRecognizer *)gesture {
    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) {
        if (self.morphing || !self.touchLight) return;
        CGPoint point = [gesture locationInView:self];
        CGFloat prior = ((CALayer *)self.touchLight.presentationLayer ?: self.touchLight).opacity;
        [self updateSurfaceLight:point];
        if (state == UIGestureRecognizerStateBegan) {
            [self.touchLight removeAnimationForKey:@"Vitrine.TouchLight"];
            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            fade.fromValue = @(prior); fade.toValue = @1; fade.duration = 0.09;
            [self.touchLight addAnimation:fade forKey:@"Vitrine.TouchLight"];
        }
    } else if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        if (self.elasticDrag) return; // the pan still owns this contact
        if (self.touchLight) {
            CGFloat prior = ((CALayer *)self.touchLight.presentationLayer ?: self.touchLight).opacity;
            [self.touchLight removeAnimationForKey:@"Vitrine.TouchLight"];
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            self.touchLight.opacity = 0;
            [CATransaction commit];
            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            fade.fromValue = @(prior); fade.toValue = @0; fade.duration = 0.22;
            [self.touchLight addAnimation:fade forKey:@"Vitrine.TouchLight"];
        }
        // UIKit may clear scroll.tracking after delivering this callback.
        // Recheck once after the same touch dispatch has finished.
        __weak SGRDropdownPanel *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf settleElasticInteraction]; });
    }
}
- (void)resetElastic {
    self.selectionTracking = NO;
    self.selectionLastTime = 0;
    self.selectionFast = NO;
    if (!self.elasticEnabled) return;
    self.edgeFingerActive = NO;
    self.edgeFingerOffset = 0;
    self.bottomFingerPull = 0;
    [self cancelBottomEdgeReturn];
    [self updateBottomEdgeGap:0 nativeEdge:0];
    self.scrollEdgeActive = NO;
    self.scrollEdgePeak = 0;
    self.elasticGeneration++; self.elasticReturning = NO;
    [self.layer removeAnimationForKey:@"Vitrine.ElasticReturn"];
    [self.touchLight removeAllAnimations];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.touchLight.opacity = 0;
    [CATransaction commit];
    if (!self.elasticDrag && CGAffineTransformIsIdentity(self.transform) && ![self.layer animationForKey:@"transform"]) return;
    self.elasticDrag = NO;
    self.dragIsScrolling = YES; // suppress selection on the interrupted touch
    [self highlightPress:nil notify:NO];
    [self.layer removeAllAnimations];
    self.transform = CGAffineTransformIdentity;
}
- (BOOL)rowSelectionCanStartAtPoint:(CGPoint)point {
    // Ordinary long lists belong to the scroll view. The dedicated provider
    // list gives its rows selection even on a tiny viewport; its gutters can
    // still reach offscreen providers if the physical screen cannot fit all.
    return self.elasticEnabled && !self.sourceContact && !self.elasticReturning &&
        !self.bottomReturnLink && (self.liveSourceRows || !self.scroll.scrollEnabled) &&
        !self.scroll.dragging && !self.scroll.decelerating &&
        point.x >= CGRectGetMinX(self.bounds)+kDropdownSelectionEdgeGrip &&
        point.x <= CGRectGetMaxX(self.bounds)-kDropdownSelectionEdgeGrip &&
        // Pending providers still occupy a real row. They may own the touch,
        // but must never become an executable selection until enabled.
        [self sourceRowAtPoint:point includeDisabled:self.liveSourceRows] != nil;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    // The opening contact is already owned by the presentation's raw
    // event route. Never let a competing panel recognizer claim it.
    if (self.sourceContact) return NO;
    if (recognizer == self.rowHold) {
        return [self rowSelectionCanStartAtPoint:[touch locationInView:self]];
    }
    if (recognizer != self.selectionPan || !self.elasticEnabled) return YES;
    // Sliders, switches and hosted scrolling controls must retain their own gestures.
    for (UIView *view = touch.view; view && view != self; view = view.superview) {
        if ([view isKindOfClass:UIControl.class] && ![view isKindOfClass:SGRDropdownPress.class] &&
            ![view.accessibilityIdentifier isEqualToString:@"Vitrine.Dropdown.Back"]) return NO;
        if ([view isKindOfClass:UIScrollView.class] && view != self.scroll) return NO;
    }
    self.touchStartOffset = self.scroll.contentOffset;
    return !self.morphing;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer != self.selectionPan || !self.elasticEnabled) return YES;
    if (self.morphing || self.sourceContact || self.rowHoldSelecting) return NO;
    if (self.scroll.hidden || !self.scroll.scrollEnabled) return YES;
    CGPoint v = [self.selectionPan velocityInView:self.superview];
    CGFloat maximum = MAX(0,
        self.scroll.contentSize.height-self.scroll.bounds.size.height);
    if (maximum <= 0.5) return YES;

    // A scrollable panel has exactly one owner of vertical motion,
    // including reversals and movement beyond either edge.
    if (self.scrollEdgeActive) return NO;
    return fabs(v.x) > fabs(v.y)*1.8;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
 shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    if (recognizer == self.surfaceTouch || other == self.surfaceTouch) return YES;
    return (recognizer == self.selectionPan && other == self.scroll.panGestureRecognizer) ||
           (other == self.selectionPan && recognizer == self.scroll.panGestureRecognizer);
}
- (SGRDropdownPress *)rowAtScrollPoint:(CGPoint)point includeDisabled:(BOOL)includeDisabled {
    // Coordinates are in the UIScrollView viewport (including contentOffset).
    // Group separators and header chrome never own a row contact.
    for (SGRDropdownPress *press in self.allButtons) {
        if ((!includeDisabled && !press.enabled) || press.hidden) continue;
        CGRect area = [press convertRect:press.bounds toView:self.scroll];
        if (CGRectContainsPoint(area, point)) return press;
    }
    return nil;
}
- (SGRDropdownPress *)pressAtScrollPoint:(CGPoint)point {
    return [self rowAtScrollPoint:point includeDisabled:NO];
}
- (void)highlightPress:(SGRDropdownPress *)press notify:(BOOL)notify {
    if (self.draggedPress == press && (press || !self.elasticEnabled)) return;
    self.draggedPress = press;
    for (SGRDropdownPress *button in self.allButtons) {
        BOOL highlighted = button == press;
        if (button.highlighted != highlighted) button.highlighted = highlighted;
    }
    if (press && notify) {
        [self.selectionFeedback selectionChanged];
        [self.selectionFeedback prepare];
    }
}
- (SGRDropdownPress *)sourcePressAtPoint:(CGPoint)point {
    return [self sourceRowAtPoint:point includeDisabled:NO];
}
- (SGRDropdownPress *)sourceRowAtPoint:(CGPoint)point includeDisabled:(BOOL)includeDisabled {
    if (!self.window || self.morphing || self.waitingForDeferred ||
        !self.userInteractionEnabled || self.hidden || self.alpha < 0.99 ||
        self.scroll.hidden || self.scroll.alpha < 0.99 ||
        !CGRectContainsPoint(self.bounds, point)) return nil;
    CGPoint inScroll = [self convertPoint:point toView:self.scroll];
    // Do not select an offscreen row, the header, or a separator.
    if (!CGRectContainsPoint(self.scroll.bounds, inScroll)) return nil;
    SGRDropdownPress *press = [self rowAtScrollPoint:inScroll includeDisabled:includeDisabled];
    return press.alpha > 0.99 ? press : nil;
}
- (void)showSourcePreview:(SGRDropdownPress *)press notify:(BOOL)notify {
    BOOL changed = self.sourcePreviewPress != press;
    // If a fast movement arrives while a previous slow tween is still in
    // flight, finish that tween even when the candidate hasn't changed.
    if (!changed && (press ? (!self.selectionFast || !self.sourcePreviewGlass.layer.animationKeys.count)
                          : self.sourcePreviewGlass.alpha == 0)) return;
    self.sourcePreviewPress = press;
    if (!press) {
        [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : 0.20
                              delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ self.sourcePreviewGlass.alpha = 0; } completion:nil];
        return;
    }
    CGRect target = [press convertRect:CGRectInset(press.bounds, 2, 2) toView:self.body];
    CGFloat radius = MIN(press.isTile ? 18 : 20, MIN(target.size.width,target.size.height)*0.5);
    if (CGRectIsEmpty(target) || CGRectIsNull(target) || CGRectIsInfinite(target) ||
        !isfinite(radius) || radius <= 0) {
        [self showSourcePreview:nil notify:NO];
        return;
    }
    UIView *glass = self.sourcePreviewGlass;
    if (!glass) {
        if (SGUseLegacyGlass()) {
            SGLegacyGlassView *optical = [[SGLegacyGlassView alloc] initWithFrame:target];
            optical.clear = YES;
            optical.blurRadius = 2;
            optical.lensScale = 0.35;
            optical.contentView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
            glass = optical;
        } else {
            glass = [[UIView alloc] initWithFrame:target];
            glass.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
            glass.layer.cornerCurve = kCACornerCurveContinuous;
        }
        glass.userInteractionEnabled = NO;
        glass.isAccessibilityElement = NO;
        glass.accessibilityIdentifier = @"Vitrine.Dropdown.SourceSelection";
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        glass.alpha = 0;
        self.sourcePreviewGlass = glass;
    }
    if (glass.superview != self.body) [self.body insertSubview:glass atIndex:0];
    CGRect prior = (glass.layer.presentationLayer ?: glass.layer).frame;
    CGFloat travel = hypot(CGRectGetMidX(target)-CGRectGetMidX(prior),
                           CGRectGetMidY(target)-CGRectGetMidY(prior));
    BOOL immediate = UIAccessibilityIsReduceMotionEnabled() || self.selectionFast ||
                     glass.alpha < 0.01 || travel > 2*kRow;
    if ([glass isKindOfClass:SGLegacyGlassView.class]) {
        SGLegacyGlassView *optical = (SGLegacyGlassView *)glass;
        if (optical.cornerRadius != radius) optical.cornerRadius = radius;
    } else glass.layer.cornerRadius = radius;
    if (immediate) {
        // Stop the old model/presentation animation, rather than queueing
        // another 160ms move. Geometry and opacity land on this candidate
        // in the current transaction; the glass's own optics are untouched.
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        [glass.layer removeAllAnimations];
        glass.frame = target;
        glass.alpha = 1;
        [CATransaction commit];
    } else {
        [UIView animateWithDuration:kDropdownSelectionSlideTime
                              delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                         animations:^{ glass.frame = target; glass.alpha = 1; } completion:nil];
    }
    if (notify && changed) {
        [self.selectionFeedback selectionChanged];
        [self.selectionFeedback prepare];
    }
}
// Touch locations returned by UIKit are in the currently transformed
// panel. Undo only our selection pose about its centre so hit testing and
// displacement remain in a fixed rest coordinate space, even at a row edge.
- (CGPoint)restPointForSelection:(CGPoint)point {
    if (!self.selectionTracking || !self.elasticEnabled) return point;
    CGPoint center = CGPointMake(CGRectGetMidX(self.bounds),CGRectGetMidY(self.bounds));
    CGPoint rest = CGPointApplyAffineTransform(CGPointMake(point.x-center.x,point.y-center.y),self.transform);
    return CGPointMake(rest.x+center.x,rest.y+center.y);
}
- (void)trackSelectionAtPoint:(CGPoint)point {
    CGPoint rest = [self restPointForSelection:point];
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval elapsed = now-self.selectionLastTime;
    CGFloat distance = hypot(rest.x-self.selectionLastPoint.x,rest.y-self.selectionLastPoint.y);
    self.selectionFast = self.selectionLastTime > 0 && elapsed > 0 &&
                         distance/MAX(elapsed,1.0/240.0) >= kDropdownSelectionFastSpeed;
    self.selectionLastPoint = rest;
    self.selectionLastTime = now;
    SGRDropdownPress *press = [self sourcePressAtPoint:rest];
    // For a source-button continuation the first visible row is the origin,
    // not the button outside the menu (which would cause an immediate jump).
    if (!self.selectionTracking && (press || (self.liveSourceRows &&
        [self sourceRowAtPoint:rest includeDisabled:YES]))) {
        self.selectionTracking = YES;
        self.selectionOrigin = rest;
    }
    if (self.selectionTracking && self.elasticEnabled && !self.morphing && !self.elasticReturning) {
        CGPoint delta = CGPointMake(rest.x-self.selectionOrigin.x,rest.y-self.selectionOrigin.y);
        CGAffineTransform next = dropdownSelectionPose(delta,self.bounds.size,self.elasticAnchor);
        if (!CGAffineTransformEqualToTransform(self.transform,next)) {
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            self.transform = next;
            [CATransaction commit];
        }
    }
    [self showSourcePreview:press notify:YES];
}
- (void)finishSelectionTracking {
    self.selectionLastTime = 0;
    self.selectionFast = NO;
    if (!self.selectionTracking) return;
    self.selectionTracking = NO;
    __weak SGRDropdownPanel *weakSelf = self;
    if (!self.elasticEnabled || CGAffineTransformIsIdentity(self.transform)) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf settleElasticInteraction]; });
        return;
    }
    // Return the shallow pose independently; ordinary close/morph can
    // interrupt it via resetElastic, just as it can the full elastic return.
    CGAffineTransform initial = self.transform;
    NSUInteger generation = ++self.elasticGeneration;
    self.elasticReturning = YES;
    CABasicAnimation *returnPose = [CABasicAnimation animationWithKeyPath:@"transform"];
    returnPose.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(initial)];
    returnPose.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    returnPose.duration = 0.18;
    returnPose.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.transform = CGAffineTransformIdentity;
    [self.layer addAnimation:returnPose forKey:@"Vitrine.ElasticReturn"];
    [CATransaction commit];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.19*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        SGRDropdownPanel *live = weakSelf;
        if (!live || live.elasticGeneration != generation) return;
        live.elasticReturning = NO;
        [live settleElasticInteraction];
    });
}
- (void)holdAcrossMenu:(SGRDropdownRowSelectionRecognizer *)gesture {
    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateBegan) {
        // The recognizer accepted this down. Keep ownership even if a
        // deferred refresh removes the original row before this callback.
        self.rowHoldSelecting = YES;
        [self highlightPress:nil notify:NO];
        [self.selectionFeedback prepare];
        [self trackSelectionAtPoint:gesture.currentLocation];
    } else if (state == UIGestureRecognizerStateChanged && self.rowHoldSelecting) {
        [self trackSelectionAtPoint:gesture.currentLocation];
    } else if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        if (!self.rowHoldSelecting) return;
        SGRDropdownPress *press = state == UIGestureRecognizerStateEnded ?
            [self sourcePressAtPoint:[self restPointForSelection:gesture.currentLocation]] : nil;
        if (press != self.sourcePreviewPress) press = nil;
        self.rowHoldSelecting = NO;
        [self showSourcePreview:nil notify:NO];
        [self finishSelectionTracking];
        if (press) [press activate];
        __weak SGRDropdownPanel *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf settleElasticInteraction]; });
    }
}
- (void)dragAcrossMenu:(UIPanGestureRecognizer *)pan {
    if (self.sourceContact || self.rowHoldSelecting) return;
    UIGestureRecognizerState state = pan.state;
    if (state == UIGestureRecognizerStateBegan) {
        CGPoint offset = self.elasticEnabled ? self.touchStartOffset : self.scroll.contentOffset;
        if (self.elasticEnabled && !self.scroll.hidden) offset.y = MAX(0,MIN(offset.y,MAX(0,self.scroll.contentSize.height-self.scroll.bounds.size.height)));
        self.dragStartOffset = offset;
        self.dragIsScrolling = NO;
        self.elasticDrag = NO;
        if (self.elasticEnabled) {
            BOOL interrupted = self.elasticReturning;
            CALayer *live = (CALayer *)self.layer.presentationLayer;
            CGAffineTransform current = live ? live.affineTransform : self.transform;
            self.elasticGeneration++; self.elasticReturning = NO;
            [self.layer removeAnimationForKey:@"Vitrine.ElasticReturn"];
            self.transform = current; self.elasticStartTransform = current;
            self.elasticDrag = interrupted; // even a cancelled second pan must settle
        }
        [self.selectionFeedback prepare];
    }
    if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) {
        // On tall menus a moving scroll view wins; releasing a scroll must
        // never select a destructive command behind the finger.
        CGPoint movement = [pan translationInView:self.superview];
        CGFloat maxOffset = MAX(0,self.scroll.contentSize.height-self.scroll.bounds.size.height);
        BOOL atEdge = (movement.y > 0 && self.dragStartOffset.y <= 1) ||
                      (movement.y < 0 && self.dragStartOffset.y >= maxOffset-1);
        BOOL scrollable = self.scroll.scrollEnabled && !self.scroll.hidden && maxOffset > 0.5;
        BOOL horizontalIntent = fabs(movement.x)>fabs(movement.y)*(self.elasticEnabled ? 1.8 : 1.15);
        if (scrollable && (self.elasticEnabled ?
            (fabs(self.scroll.contentOffset.y-self.dragStartOffset.y)>2 || (!horizontalIntent && !atEdge && !self.elasticDrag)) :
            fabs(self.scroll.contentOffset.y-self.dragStartOffset.y)>7)) {
            self.dragIsScrolling = YES;
            if (self.elasticEnabled && self.elasticDrag) {
                // Reversing an edge pull into available content must resume
                // scrolling rather than pin the list or stretch its width.
                self.elasticDrag = NO;
                self.transform = CGAffineTransformIdentity;
            }
        }
        if (self.elasticEnabled && !self.dragIsScrolling) {
            CGPoint delta = [pan translationInView:self.superview];
            // Preserve vertical scrolling on long menus; horizontal pulls and
            // drags on a non-scrolling surface become elastic after 22pt.
            BOOL horizontal = horizontalIntent;
            if (self.elasticDrag || (hypot(delta.x,delta.y) > (scrollable ? 22 : 12) &&
                (horizontal || atEdge || !scrollable))) {
                if (!self.elasticDrag) self.elasticHorizontal = horizontal;
                self.elasticDrag = YES;
                [self highlightPress:nil notify:NO];
                // Use the anchor-facing edge as the pivot. Opposite edges
                // carry the visible displacement, not the centre of the pane.
                CGFloat dx = delta.x/(1+fabs(delta.x)/104.0);
                CGFloat dy = delta.y/(1+fabs(delta.y)/104.0);
                CGFloat width = MAX(1,self.bounds.size.width), height = MAX(1,self.bounds.size.height);
                // Short menus have no scroll owner. Blend both poses using
                // the current displacement, rather than locking to the axis
                // first crossed. Long lists retain their scroll/edge ownership.
                CGFloat horizontalWeight = scrollable ? (self.elasticHorizontal ? 1 : 0) :
                    morphSmooth((fabs(delta.x) / MAX(1, fabs(delta.x) + fabs(delta.y)) - 0.30) / 0.40);
                CGFloat px = (self.elasticAnchor.x-0.5)*width;
                CGFloat py = (self.elasticAnchor.y-0.5)*height;
                CGFloat hsx = 1 + MIN(scrollable ? 0.018 : 0.028,fabs(dx)/width*(scrollable ? 0.07 : 0.12));
                CGFloat hsy = 1 - MIN(0.025,fabs(dx)/width*0.10);
                CGFloat htx = (1-hsx)*px + dx*0.12;
                CGFloat hty = (1-hsy)*py + dy*0.08*0.12;
                CGFloat vdy = dy * (dy < 0 ? 1.20 : 0.85);
                CGFloat vsx = dropdownVerticalWidthScale(vdy,width,self.isSubmenu);
                CGFloat vsy = 1 + MIN(self.isSubmenu ? 0.040 : 0.055,fabs(vdy)/height*(self.isSubmenu ? 0.36 : 0.32));
                CGFloat vtx = vdy < 0 ? dropdownLowerPullTranslation(vsx,width)
                                      : dropdownUpperPullTranslation(vsx,width,self.elasticAnchor.x);
                CGFloat vty = (1-vsy)*py + vdy*(self.isSubmenu ? 0.62 : 0.30);
                CGFloat sx = morphMix(vsx,hsx,horizontalWeight), sy = morphMix(vsy,hsy,horizontalWeight);
                CGFloat tx = morphMix(vtx,htx,horizontalWeight), ty = morphMix(vty,hty,horizontalWeight);
                CGFloat blend = morphSmooth(hypot(delta.x,delta.y)/45);
                CGAffineTransform base = self.elasticStartTransform;
                self.transform = CGAffineTransformMake(morphMix(base.a,sx,blend),0,0,morphMix(base.d,sy,blend),
                    morphMix(base.tx,tx,blend),morphMix(base.ty,ty,blend));
                [self updateSurfaceLight:[pan locationInView:self]];
                return;
            }
        }
        if (self.elasticEnabled) {
            // The row recognizer owns selection. This recognizer owns only
            // elastic motion and scrolling, never switches into selection.
            [self highlightPress:nil notify:NO];
            return;
        }
        SGRDropdownPress *candidate = (self.dragIsScrolling || self.scroll.hidden) ? nil :
            [self pressAtScrollPoint:[pan locationInView:self.scroll]];
        [self highlightPress:candidate notify:!self.dragIsScrolling];
    }
    if (state == UIGestureRecognizerStateEnded || state == UIGestureRecognizerStateCancelled ||
        state == UIGestureRecognizerStateFailed) {
        if (self.elasticDrag) {
            self.elasticDrag = NO;
            self.dragIsScrolling = NO;
            [self highlightPress:nil notify:NO];
            // Sample an underdamped return explicitly. Model is identity;
            // the presentation runs through a small overshoot, then settles.
            CGAffineTransform initial = self.transform;
            NSUInteger generation = ++self.elasticGeneration;
            self.elasticReturning = YES;
            NSMutableArray *values = [NSMutableArray arrayWithCapacity:61];
            for (NSUInteger i=0;i<=60;i++) {
                CGFloat t=(CGFloat)i/60, q=1-dropdownSpringProgress(t,5.8,8.0);
                CGAffineTransform v=CGAffineTransformMake(1+(initial.a-1)*q,0,0,1+(initial.d-1)*q,initial.tx*q,initial.ty*q);
                [values addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(v)]];
            }
            CAKeyframeAnimation *spring=[CAKeyframeAnimation animationWithKeyPath:@"transform"];
            spring.values=values; spring.duration=0.68; spring.calculationMode=kCAAnimationLinear;
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            self.transform=CGAffineTransformIdentity;
            [self.layer addAnimation:spring forKey:@"Vitrine.ElasticReturn"];
            [CATransaction commit];
            if (self.touchLight) {
                // The light follows the pan even if the long press was cancelled.
                [CATransaction begin]; [CATransaction setDisableActions:YES];
                self.touchLight.opacity=0; [CATransaction commit];
                CABasicAnimation *fade=[CABasicAnimation animationWithKeyPath:@"opacity"];
                fade.fromValue=@1; fade.toValue=@0; fade.duration=0.23;
                [self.touchLight addAnimation:fade forKey:@"Vitrine.TouchLight"];
            }
            __weak SGRDropdownPanel *weakSelf=self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.69*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                SGRDropdownPanel *strongSelf=weakSelf;
                if (!strongSelf || strongSelf.elasticGeneration!=generation) return;
                strongSelf.elasticReturning=NO;
                [strongSelf settleElasticInteraction];
            });
            return;
        }
        SGRDropdownPress *selection = self.elasticEnabled || self.dragIsScrolling || self.scroll.hidden || state != UIGestureRecognizerStateEnded ? nil :
            [self pressAtScrollPoint:[pan locationInView:self.scroll]];
        [self highlightPress:nil notify:NO];
        if (selection) [selection activate];
        self.dragIsScrolling = NO;
        if (self.elasticEnabled) [self settleElasticInteraction];
    }
}
// Rows, tiles and header are placed left to right; right to left they swap sides, and so does what is in each. By the
// center, as the header's chevron is turned.
static void mirrorIn(UIView *host, CGFloat width, BOOL inside) {
    for (UIView *view in host.subviews) {
        view.center = CGPointMake(width - view.center.x, view.center.y);
        if (inside) mirrorIn(view, view.bounds.size.width, NO);
    }
}
- (void)configure:(UIMenu *)menu title:(NSString *)title maxHeight:(CGFloat)maximum {
    self.menu = menu;
    self.header = nil; self.headerChevron = nil;
    for (UIView *child in [self.body.subviews copy]) [child removeFromSuperview];
    [self.tileButtons removeAllObjects];
    [self.allButtons removeAllObjects];
    self.draggedPress = nil;
    self.sourcePreviewPress = nil;
    [self.sourcePreviewGlass.layer removeAllAnimations];
    self.sourcePreviewGlass.alpha = 0;
    self.tileGroup = nil;
    CGFloat y = 0;
    if (self.liveSourceRows) {
        // A provider list has a plain title, not a tappable submenu/back row.
        UILabel *heading = textLabel(menu.title, [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], UIColor.whiteColor);
        heading.frame = CGRectMake(24, 12, kWidth-48, 24);
        heading.accessibilityTraits = UIAccessibilityTraitHeader;
        heading.isAccessibilityElement = YES;
        self.header = heading;
        [self.body addSubview:heading];
        y = 40;
    } else if (title.length) {
        UIControl *head = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, kWidth, kHeader)];
        head.accessibilityIdentifier = @"Vitrine.Dropdown.Back";
        [head addTarget:self action:@selector(backTapped) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *leading = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]];
        leading.tintColor = UIColor.whiteColor;
        leading.contentMode = UIViewContentModeScaleAspectFit;
        leading.frame = CGRectMake(25, 20, 22, 22);
        [head addSubview:leading];
        UIImageView *back = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down"]];
        back.tintColor = UIColor.whiteColor;
        back.contentMode = UIViewContentModeScaleAspectFit;
        back.frame = CGRectMake(215, 25, 12, 12);
        [head addSubview:back];
        UILabel *label = textLabel(title, [UIFont systemFontOfSize:15 weight:UIFontWeightMedium], UIColor.whiteColor);
        label.numberOfLines = 1;
        label.frame = CGRectMake(60, 19, 145, 24);
        [head addSubview:label];
        if (self.elasticEnabled) {
            leading.image = [(menu.image ?: [UIImage systemImageNamed:@"ellipsis.circle"]) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            leading.frame = CGRectMake(24,19,24,24);
            label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
            back.image = [UIImage systemImageNamed:@"chevron.forward"];
            back.transform = CGAffineTransformMakeRotation(SGRRightToLeft(self) ? -M_PI_2 : M_PI_2);
        }
        self.header = head; self.headerChevron = back;
        [self.body addSubview:head];
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(24, kHeader, kWidth-48, 1.0/UIScreen.mainScreen.scale)];
        line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.19];
        [self.body addSubview:line];
        y = kHeader+10;
    }
    NSArray<NSArray<SGRDropdownItem *> *> *groups = groupsOf(menu);
    BOOL suppressGaps = title.length > 0 && submenuSkipsSectionGaps(menu);
    y += topPadding(groups, title.length > 0 || self.liveSourceRows);
    for (NSUInteger i=0; i<groups.count; ++i) {
        NSArray<SGRDropdownItem *> *group = groups[i];
        CGFloat gap = gapBeforeGroup(groups, i, suppressGaps);
        if (gap > 0) {
            CGFloat lineY = y + (gap == kSubmenuSectionGap ? 10 :
                                 groups[i-1].firstObject.tile ? 0 : 5);
            UIView *separator = [[UIView alloc] initWithFrame:CGRectMake(24, lineY, kWidth-48, 1.0/UIScreen.mainScreen.scale)];
            separator.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
            [self.body addSubview:separator];
            y += gap;
        }
        if (group.firstObject.tile) { [self addQuick:group at:y]; y += quickHeight(group.count); }
        else for (SGRDropdownItem *item in group) { [self addRow:item at:y]; y += rowHeight(item.element); }
    }
    if (SGRRightToLeft(self)) mirrorIn(self.body, kWidth, YES);
    y += kBottomPadding;
    self.body.frame = CGRectMake(0, 0, kWidth, y);
    self.scroll.contentSize = self.body.bounds.size;
    self.actualHeight = MIN(MAX(1, y), maximum);
    self.scroll.scrollEnabled = y > self.actualHeight + 0.5;
    if (self.elasticEnabled)
        self.scroll.alwaysBounceVertical = self.scroll.scrollEnabled;
    [self updateScrollThumb];
    self.bounds = CGRectMake(0, 0, kWidth, self.actualHeight);
    [self setNeedsLayout];
}
- (void)setStackDisplacement:(CGFloat)offset {
    // Offset is the existing stack progress (0..8), not a physical
    // translation. Keep the logical centre/bounds unchanged: the parent
    // recedes toward its top-right corner while More opens in front.
    self.stackOffset = offset;
    [self updateScrollThumb];
    CGAffineTransform next = dropdownStackPose(self.bounds.size,offset);
    if (CGAffineTransformEqualToTransform(self.transform,next)) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    self.transform = next;
    [CATransaction commit];
}
- (CGFloat)submenuRowsOpacity {
    for (UIView *child in self.body.subviews)
        if (child != self.header) return child.alpha;
    return 0;
}
- (void)setSubmenuReveal:(CGFloat)reveal sourceHeight:(CGFloat)sourceHeight {
    [self setSubmenuReveal:reveal sourceHeight:sourceHeight rowOpacity:1];
}
- (void)setSubmenuReveal:(CGFloat)reveal sourceHeight:(CGFloat)sourceHeight rowOpacity:(CGFloat)rowOpacity {
    reveal=morphClamp(reveal);
    // Opening keeps the geometric aperture. Returning also fades the rows
    // on an independent clock, leaving the travelling header intact.
    CGFloat content=MIN(morphSmooth(reveal/0.30),morphClamp(rowOpacity));
    for (UIView *child in self.body.subviews) {
        if (child != self.header) child.alpha=content;
    }
    self.header.alpha=1;
    self.header.transform=CGAffineTransformMakeTranslation(0,(sourceHeight-kHeader)*0.5*(1-reveal));
    self.headerChevron.transform=CGAffineTransformMakeRotation((SGRRightToLeft(self) ? -M_PI_2 : M_PI_2)*reveal);
}
- (void)backTapped { if (self.back) self.back(); }
// The outside control is no accessibility element, so VoiceOver's two-finger scrub is its way out.
- (BOOL)accessibilityPerformEscape {
    if (!self.back) return NO;
    self.back();
    return YES;
}
@end

@class SGRDropdownPresentation;
static __weak SGRDropdownPresentation *sg_hostedTransition;
@interface SGRDropdownPresentation : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIViewController *root;
@property (nonatomic, weak) UIView *anchor;
@property (nonatomic, weak) UIView *anchorVisual;
@property (nonatomic, weak) SGRDropdownPanel *anchorHandoffPanel;
@property (nonatomic) CGFloat anchorOriginalAlpha;
@property (nonatomic) BOOL anchorHiddenByMorph;
- (BOOL)captureAnchorVisual;
- (void)prepareAnchorHandoff:(SGRDropdownPanel *)panel;
- (void)updateAnchorHandoff:(SGRDropdownPanel *)panel amount:(CGFloat)amount;
- (void)restoreAnchorHandoff;
@property (nonatomic) BOOL homeFilterAnchor;
@property (nonatomic) BOOL legacyMorph;
@property (nonatomic, readonly) BOOL usesHostedMorph;
@property (nonatomic) BOOL chrome;
@property (nonatomic) BOOL deferInitialOpen;
@property (nonatomic) BOOL morphPopping;
@property (nonatomic) BOOL closeRootFlight;
@property (nonatomic) CGFloat closeRootStart;
@property (nonatomic) CGRect closeRootSettled;
@property (nonatomic) CGFloat closeInitialLens;
@property (nonatomic) CGFloat closeInitialAlpha;
@property (nonatomic) CGFloat closeInitialContentAlpha;
@property (nonatomic) CGFloat closeInitialSubmenuRowsAlpha;
@property (nonatomic) CGFloat closeInitialParentOffset;
@property (nonatomic) CGFloat closeInitialParentRowAlpha;
@property (nonatomic, copy) NSArray<NSValue *> *closeStackFrames;
@property (nonatomic, copy) NSArray<NSNumber *> *closeStackAlphas;
@property (nonatomic, copy) NSArray<NSNumber *> *closeStackContentAlphas;
- (void)captureClosingStackBehind:(SGRDropdownPanel *)front;
- (void)applyClosingStackAtProgress:(CGFloat)t;
@property (nonatomic) CGFloat closeHostedAlpha;
@property (nonatomic) BOOL closeHostedOptics;
@property (nonatomic) BOOL closeHostedOwnBlur;
@property (nonatomic) NSInteger closeHostedBlurStep;
@property (nonatomic) BOOL morphHosted;
@property (nonatomic, strong) UIView *hostedIncoming;
@property (nonatomic, strong) NSArray *hostedOriginalFilters;
@property (nonatomic, strong) NSArray *hostedMeshes;
@property (nonatomic, strong) id hostedOriginalMesh;
@property (nonatomic) NSInteger hostedMeshIndex;
@property (nonatomic) BOOL hostedMeshProbed;
@property (nonatomic, strong) CADisplayLink *morphLink;
@property (nonatomic, weak) SGRDropdownPanel *morphPanel;
@property (nonatomic) CGRect morphFrom;
@property (nonatomic) CGRect morphTo;
@property (nonatomic) CFTimeInterval morphLastFrame;
@property (nonatomic) NSTimeInterval morphElapsed;
@property (nonatomic) NSTimeInterval morphDuration;
@property (nonatomic) BOOL morphFromParent;
@property (nonatomic) BOOL morphReversing;
@property (nonatomic, strong) UIMenuElement *reverseSelection;
@property (nonatomic) BOOL hostedTransitioning;
@property (nonatomic) BOOL hostedReturning;
@property (nonatomic, strong) UIMenu *morphPendingRoot;
@property (nonatomic, strong) UIMenu *rootMenu;
@property (nonatomic, copy) UIMenu *(^liveRowsBuilder)(void);
@property (nonatomic, strong) id liveRowsObserver;
@property (nonatomic) BOOL liveRowsPending;
// Preserve the resolved More menu, the same glass panel and its scroll
// position while the native voice picker is hosted in that panel.
@property (nonatomic, strong) UIMenu *liveRowsSourceMenu;
@property (nonatomic) CGRect liveRowsSourceFrame;
@property (nonatomic) CGPoint liveRowsSourceOffset;
- (BOOL)returnHostedRows;
- (BOOL)transitionToLiveRows:(UIMenu *(^)(void))builder notification:(NSNotificationName)name object:(id)object;
- (void)refreshLiveRows;
- (void)beginHostedTransitionForPanel:(SGRDropdownPanel *)panel from:(CGRect)from target:(CGRect)target content:(UIView *)content;
@property (nonatomic, strong) UIViewController *embedded;
@property (nonatomic) BOOL embeddedFollowsContentSize;
@property (nonatomic, copy) SGRDropdownFinish finish;
@property (nonatomic, strong) NSMutableArray<SGRDropdownPanel *> *panels;
@property (nonatomic, strong) NSMutableArray<NSString *> *menuIDs;
@property (nonatomic) CGRect origin;
@property (nonatomic) BOOL closing;
@property (nonatomic) BOOL popping;
@property (nonatomic) BOOL waitingForOwnedRows;
@property (nonatomic, weak) UITouch *sourceTouch;
@property (nonatomic, weak) UIWindow *sourceTouchWindow;
@property (nonatomic) CGPoint sourceTouchOrigin;
@property (nonatomic) CGPoint sourceTouchPoint;
@property (nonatomic) BOOL sourceTouchMoved;
- (void)beginSourceTouch:(UITouch *)touch;
- (void)continueSourceTouch:(UITouch *)touch phase:(UITouchPhase)phase;
- (void)refreshSourcePreview;
- (void)clearSourceTouch;
- (void)finishDismiss:(UIMenuElement *)element;
- (BOOL)start:(UIMenu *)menu from:(UIView *)anchor finish:(SGRDropdownFinish)finish;
- (void)update:(UIMenu *)menu;
- (void)dismiss:(UIMenuElement *)element;
- (void)pushMenu:(UIMenu *)menu title:(NSString *)title;
- (void)popMenu;
- (void)showContent:(UIViewController *)controller preferredSize:(CGSize)size expanding:(BOOL)expanding;
- (void)refreshContentSize:(UIViewController *)controller;
- (CGRect)embeddedFrameForSize:(CGSize)size;
- (void)loadMenu:(UIMenu *)menu intoPanel:(SGRDropdownPanel *)panel title:(NSString *)title maximum:(CGFloat)maximum;
- (void)reflowPanel:(SGRDropdownPanel *)panel;
- (CGFloat)homeFilterYForHeight:(CGFloat)height;
- (void)animatePanelAppearance:(SGRDropdownPanel *)panel over:(SGRDropdownPanel *)parent;
- (void)finishPlayerMorph;
- (BOOL)beginCollapse:(SGRDropdownPanel *)panel to:(CGRect)destination popping:(BOOL)popping selection:(UIMenuElement *)selection;
- (CGRect)currentAnchorFrame;
- (CGRect)chromeSourceForPanel:(SGRDropdownPanel *)panel over:(SGRDropdownPanel *)parent;
- (void)finishHostedOptics;
- (void)applyStackParent:(SGRDropdownPanel *)parent child:(SGRDropdownPanel *)child offset:(CGFloat)offset rowAlpha:(CGFloat)rowAlpha;
- (void)restoreStackAppearance;
- (void)tickPlayerMorph:(CADisplayLink *)link;
- (BOOL)transitionToContent:(UIViewController *)controller preferredSize:(CGSize)size expanding:(BOOL)expanding;
@end

// Resolve the visible source independently of the interaction proxy.
// Restrict candidates to small views that occupy the actual source rect.

static BOOL dropdownAnchorMatches(
    UIView *view,
    UIWindow *window,
    CGRect target,
    CGFloat *score
) {
    if (!view || view == window ||
        [view isKindOfClass:UIWindow.class] ||
        view.hidden || view.alpha < 0.01 ||
        view.layer.hidden || view.layer.opacity < 0.01)
        return NO;

    if ([NSStringFromClass(view.class)
        isEqualToString:@"SGRDropdownNativeOverlay"])
        return NO;

    CGRect rect = [view convertRect:view.bounds toView:window];

    if (CGRectIsEmpty(rect) ||
        CGRectIsNull(rect) ||
        CGRectIsInfinite(rect))
        return NO;

    CGFloat tw = MAX(1,target.size.width);
    CGFloat th = MAX(1,target.size.height);

    CGFloat wr = rect.size.width/tw;
    CGFloat hr = rect.size.height/th;

    if (wr < 0.65 || wr > 1.45 ||
        hr < 0.65 || hr > 1.45)
        return NO;

    CGFloat distance = hypot(
        CGRectGetMidX(rect)-CGRectGetMidX(target),
        CGRectGetMidY(rect)-CGRectGetMidY(target)
    );

    if (distance > MAX(8,MIN(tw,th)*0.18))
        return NO;

    CGRect overlap = CGRectIntersection(rect,target);
    if (CGRectIsEmpty(overlap)) return NO;

    CGFloat intersection =
        overlap.size.width*overlap.size.height;

    CGFloat smaller = MIN(
        rect.size.width*rect.size.height,tw*th
    );

    if (intersection/MAX(1,smaller) < 0.80)
        return NO;

    CGFloat rank =
        100 - 3*distance -
        35*(fabs(log(wr))+fabs(log(hr)));

    if ([view isKindOfClass:UIControl.class])
        rank += 25;

    if (view.accessibilityTraits &
        UIAccessibilityTraitButton)
        rank += 12;

    rank += MIN(8,view.subviews.count*2);

    if (score) *score = rank;
    return YES;
}

static void dropdownCollectAnchorCandidates(
    UIView *view,
    UIWindow *window,
    CGRect target,
    NSMutableArray<NSDictionary *> *results
) {
    if (view.hidden || view.alpha < 0.01 ||
        view.layer.hidden || view.layer.opacity < 0.01)
        return;

    CGRect rect =
        [view convertRect:view.bounds toView:window];

    if (view.clipsToBounds &&
        !CGRectIntersectsRect(rect,target))
        return;

    CGFloat score = 0;

    if (dropdownAnchorMatches(
        view,window,target,&score)) {
        [results addObject:@{
            @"view":view,
            @"score":@(score)
        }];
    }

    for (UIView *child in view.subviews)
        dropdownCollectAnchorCandidates(
            child,window,target,results
        );
}

static BOOL dropdownAnchorImageHasPixels(UIImage *image) {
    if (!image.CGImage) return NO;

    unsigned char pixels[16*16*4] = {0};

    CGColorSpaceRef space =
        CGColorSpaceCreateDeviceRGB();

    CGContextRef context = CGBitmapContextCreate(
        pixels,16,16,8,16*4,space,
        kCGImageAlphaPremultipliedLast |
        kCGBitmapByteOrder32Big
    );

    CGColorSpaceRelease(space);

    if (!context) return NO;

    CGContextDrawImage(
        context,CGRectMake(0,0,16,16),image.CGImage
    );

    CGContextRelease(context);

    for (NSUInteger i=3;i<sizeof(pixels);i+=4)
        if (pixels[i]>18) return YES;

    return NO;
}

static UIImage *dropdownRenderAnchor(UIView *view) {
    if (!view.window ||
        CGRectIsEmpty(view.bounds))
        return nil;

    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat defaultFormat];

    format.opaque = NO;
    format.scale = MIN(2.0,UIScreen.mainScreen.scale);

    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc]
            initWithSize:view.bounds.size format:format];

    CGRect rect = (CGRect){
        CGPointZero,view.bounds.size
    };

    UIImage *image = [renderer imageWithActions:
        ^(__unused UIGraphicsImageRendererContext *ctx) {
            [view drawViewHierarchyInRect:rect
                      afterScreenUpdates:NO];
        }];

    if (dropdownAnchorImageHasPixels(image))
        return image;

    image = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *ctx) {
            CGContextTranslateCTM(
                ctx.CGContext,
                -view.bounds.origin.x,
                -view.bounds.origin.y
            );
            [view.layer renderInContext:ctx.CGContext];
        }];

    return dropdownAnchorImageHasPixels(image)
        ? image : nil;
}

@implementation SGRDropdownPresentation

- (void)beginSourceTouch:(UITouch *)touch {
    if (!SGBelowiOS26() || self.closing || self.embedded ||
        self.sourceTouch || !touch || touch.phase != UITouchPhaseBegan ||
        !touch.window || touch.window != self.anchor.window ||
        touch.window.windowScene != self.window.windowScene) return;
    self.sourceTouch = touch;
    self.sourceTouchWindow = touch.window;
    self.sourceTouchOrigin = [touch locationInView:touch.window];
    self.sourceTouchPoint = self.sourceTouchOrigin;
    self.sourceTouchMoved = NO;
    self.panels.lastObject.sourceContact = touch;
    [self.panels.lastObject.selectionFeedback prepare];
}
- (BOOL)currentSourcePoint:(CGPoint *)point {
    UIWindow *source = self.sourceTouchWindow;
    SGRDropdownPanel *panel = self.panels.lastObject;
    if (!source || !self.window || source != self.anchor.window ||
        source.windowScene != self.window.windowScene || !self.sourceTouch ||
        !self.sourceTouchMoved || self.closing || self.popping || self.embedded ||
        self.hostedTransitioning || self.morphLink || !panel || panel.morphing ||
        panel.waitingForDeferred || !panel.userInteractionEnabled || panel.alpha < 0.99) return NO;
    CGPoint overlay = [self.window convertPoint:self.sourceTouchPoint fromWindow:source];
    *point = [panel convertPoint:overlay fromView:self.window];
    return YES;
}
- (SGRDropdownPress *)currentSourcePress {
    CGPoint point;
    if (![self currentSourcePoint:&point]) return nil;
    SGRDropdownPanel *panel = self.panels.lastObject;
    return [panel sourcePressAtPoint:[panel restPointForSelection:point]];
}
- (void)refreshSourcePreview {
    if (!self.sourceTouch || !self.sourceTouchMoved) return;
    CGPoint point;
    SGRDropdownPanel *panel = self.panels.lastObject;
    if ([self currentSourcePoint:&point]) [panel trackSelectionAtPoint:point];
    else [panel showSourcePreview:nil notify:NO];
}
- (void)clearSourceTouch {
    self.sourceTouch = nil;
    self.sourceTouchWindow = nil;
    self.sourceTouchMoved = NO;
    for (SGRDropdownPanel *panel in self.panels) {
        panel.sourceContact = nil;
        [panel showSourcePreview:nil notify:NO];
        [panel finishSelectionTracking];
    }
}
- (void)continueSourceTouch:(UITouch *)touch phase:(UITouchPhase)phase {
    // Identity, not proximity, ties every move/up to the original down.
    if (!touch || touch != self.sourceTouch) return;
    if (phase == UITouchPhaseCancelled || !self.sourceTouchWindow || !touch.window ||
        touch.window.windowScene != self.sourceTouchWindow.windowScene || self.closing) {
        [self clearSourceTouch];
        return;
    }
    if (phase != UITouchPhaseMoved && phase != UITouchPhaseEnded) return;
    self.sourceTouchPoint = [self.sourceTouchWindow convertPoint:[touch locationInView:touch.window]
                                                      fromWindow:touch.window];
    if (phase == UITouchPhaseMoved) {
        CGPoint start = self.sourceTouchOrigin, point = self.sourceTouchPoint;
        // A stationary tap opens the menu without selecting what unfolded
        // beneath it. Include horizontal travel for the quick-action row.
        if (hypot(point.x-start.x,point.y-start.y) > 4) self.sourceTouchMoved = YES;
        [self refreshSourcePreview];
        return;
    }
    SGRDropdownPanel *panel = self.panels.lastObject;
    SGRDropdownPress *selection = [self currentSourcePress];
    // Never commit a different row that appeared under the finger due to
    // a deferred rebuild or a final movement outside the visible viewport.
    if (selection != panel.sourcePreviewPress) selection = nil;
    [self clearSourceTouch];
    if (selection) {
        // Let UIKit finish delivering the original up before invoking the
        // command. A replaced/dismissed panel must not receive that up.
        __weak SGRDropdownPresentation *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRDropdownPresentation *owner = weakSelf;
            if (!owner || owner.closing || owner.popping || owner.panels.lastObject != panel ||
                ![panel.allButtons containsObject:selection] || !panel.window) return;
            [selection activate];
        });
    }
}

- (BOOL)captureAnchorVisual {
    if (!self.legacyMorph) return NO;

    if (self.anchorVisual.window)
        return YES;

    if (self.anchorHiddenByMorph)
        [self restoreAnchorHandoff];

    UIView *anchor = self.anchor;
    UIWindow *sourceWindow = anchor.window;

    if (!sourceWindow) return NO;

    CGRect reference =
        [anchor convertRect:anchor.bounds toView:sourceWindow];

    if (CGRectIsEmpty(reference)) return NO;

    NSMutableArray<NSDictionary *> *candidates =
        [NSMutableArray array];

    NSArray<UIWindow *> *windows =
        sourceWindow.windowScene.windows ?: @[sourceWindow];

    for (UIWindow *window in windows) {
        if (window == self.window ||
            window.hidden || window.alpha < 0.01 ||
            window.windowLevel > sourceWindow.windowLevel)
            continue;

        CGRect target = window == sourceWindow
            ? reference
            : [window convertRect:reference
                       fromWindow:sourceWindow];

        dropdownCollectAnchorCandidates(
            window,window,target,candidates
        );
    }

    [candidates sortUsingComparator:
        ^NSComparisonResult(NSDictionary *a,NSDictionary *b) {
            return [b[@"score"] compare:a[@"score"]];
        }];

    UIView *visual = nil;
    UIImage *image = nil;

    NSUInteger checked = 0;

    for (NSDictionary *entry in candidates) {
        if (++checked > 16) break;

        UIView *candidate = entry[@"view"];
        UIImage *rendered = dropdownRenderAnchor(candidate);

        if (!rendered) continue;

        visual = candidate;
        image = rendered;
        break;
    }

    // Prefer a tight enclosing visual host when available:
    // it can contain separate glass, glyph and touch-overlay children.
    for (NSUInteger i=0;visual && i<3;i++) {
        UIView *parent = visual.superview;

        if (!parent || !parent.window) break;

        UIWindow *window = parent.window;

        CGRect target = window == sourceWindow
            ? reference
            : [window convertRect:reference
                       fromWindow:sourceWindow];

        if (!dropdownAnchorMatches(
            parent,window,target,NULL))
            break;

        UIImage *parentImage = dropdownRenderAnchor(parent);
        if (!parentImage) break;

        visual = parent;
        image = parentImage;
    }

    if (!visual || !image) {
        return NO;
    }

    self.anchorVisual = visual;

    // The raster above is only a candidate visibility probe. Do not display
    // it: a detached render of a backdrop view loses its live source colour.


    return YES;
}

- (void)prepareAnchorHandoff:(SGRDropdownPanel *)panel {
    if (![self captureAnchorVisual]) return;
    UIView *visual = self.anchorVisual;
    if (!visual) return;

    if (!self.anchorHiddenByMorph) {
        self.anchorOriginalAlpha = visual.layer.opacity;
        self.anchorHiddenByMorph = YES;
    }
    self.anchorHandoffPanel = panel;
}

- (void)updateAnchorHandoff:(SGRDropdownPanel *)panel
                    amount:(CGFloat)amount {
    UIView *visual = self.anchorVisual;
    if (!visual || self.anchorHandoffPanel != panel || !self.anchorHiddenByMorph)
        return;

    amount = morphClamp(amount);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // Leave the actual button in its original window, where its backdrop
    // retains the page colour. Crossfade it in place with the live lens.
    // No detached grey raster, and no button face travelling with the pane.
    visual.layer.opacity = self.anchorOriginalAlpha*amount;
    panel.morphGlass.alpha = 1-amount;
    panel.morphEdgeFilm.opacity = 1-amount;

    [CATransaction commit];
}

- (void)restoreAnchorHandoff {
    UIView *visual = self.anchorVisual;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (self.anchorHiddenByMorph && visual)
        visual.layer.opacity = self.anchorOriginalAlpha;


    self.anchorHiddenByMorph = NO;

    self.anchorHandoffPanel = nil;
    self.anchorVisual = nil;

    [CATransaction commit];
}
- (BOOL)start:(UIMenu *)menu from:(UIView *)anchor finish:(SGRDropdownFinish)finish {
    if (!anchor.window.windowScene || !menu) return NO;
    self.anchor = anchor;
    self.homeFilterAnchor = [anchor.accessibilityLabel isEqualToString:@"Filter Home"];
    self.chrome = SGBelowiOS26() && !SGUseLegacyGlass();
    self.legacyMorph = SGBelowiOS26() && SGUseLegacyGlass() && !UIAccessibilityIsReduceMotionEnabled();
    self.rootMenu = menu;
    self.finish = finish;
    self.panels = [NSMutableArray array];
    self.menuIDs = [NSMutableArray array];
    self.window = [[UIWindow alloc] initWithWindowScene:anchor.window.windowScene];
    self.window.frame = anchor.window.bounds;
    self.window.windowLevel = UIWindowLevelAlert + 1;
    self.window.backgroundColor = UIColor.clearColor;
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.root = [UIViewController new];
    self.root.view = [[UIView alloc] initWithFrame:self.window.bounds];
    self.root.view.backgroundColor = UIColor.clearColor;
    self.window.rootViewController = self.root;
    UIControl *outside = [[UIControl alloc] initWithFrame:self.root.view.bounds];
    outside.autoresizingMask = UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [outside addTarget:self action:@selector(outsideTapped:event:) forControlEvents:UIControlEventTouchUpInside];
    [self.root.view addSubview:outside];
    // Capture before the new window can cancel UIControl tracking or hide
    // its source during the morph. Only accept the actual anchor subtree.
    UITouch *openingTouch = sg_dropdownOpeningTouch;
    if (openingTouch.view && [openingTouch.view isDescendantOfView:anchor])
        [self beginSourceTouch:openingTouch];
    self.window.hidden = NO;
    CGRect from = [anchor convertRect:anchor.bounds toView:nil];
    CGFloat width = CGRectGetWidth(self.window.bounds);
    CGFloat x = MIN(width-kWidth-12, MAX(12, CGRectGetMaxX(from)-kWidth));
    CGFloat top = MAX(62, self.window.safeAreaInsets.top);
    CGFloat y = CGRectGetMinY(from) <= top + 24 ? top : CGRectGetMinY(from);
    CGFloat available = CGRectGetHeight(self.window.bounds)-self.window.safeAreaInsets.bottom-12;
    // Deferred-only menus must reserve a loading row before their callbacks
    // arrive; otherwise UIKit buttons near the bottom anchor a 10pt panel.
    SGRDropdownResolution *probe = [[SGRDropdownResolution alloc] initWithMenu:menu];
    CGFloat wanted = MIN(kPanelMaximum, contentHeight([probe snapshot], NO));
    if (y+wanted > available) y = MAX(top, available-wanted);
    self.origin = CGRectMake(x, y, kWidth, wanted);
    [self pushMenu:menu title:nil];
    SGRGlassGroupMenuTransition(anchor, YES, nil, YES);
    return YES;
}
// A submenu keeps the same lower edge as the menu stack, rather than a
// constant offset from its parent top. On the measured iOS 26 player menu,
// a 418pt More panel begins at y=164, while a 508pt More begins at y=74:
// both end at y=582 (root y=62 + max stack height 520).
- (CGFloat)submenuStackBottom {
    CGFloat safeBottom = CGRectGetHeight(self.root.view.bounds) - self.window.safeAreaInsets.bottom - 12;
    return MIN(safeBottom, CGRectGetMinY(self.origin) + kPanelMaximum);
}
- (CGFloat)minimumSubmenuTop:(UIMenu *)menu {
    (void)menu;

    CGFloat bottom = [self submenuStackBottom];

    // Every Legacy submenu follows the same stack policy.
    // No Player identifiers participate in layout.
    return MIN(
        bottom-1,
        MAX(
            62,
            CGRectGetMinY(self.origin) +
                kSubmenuDrop
        )
    );
}
- (CGFloat)submenuYForHeight:(CGFloat)height menu:(UIMenu *)menu {
    return MAX([self minimumSubmenuTop:menu], [self submenuStackBottom] - height);
}
- (CGFloat)submenuAvailableHeight:(UIMenu *)menu {
    return MAX(1, [self submenuStackBottom] - [self minimumSubmenuTop:menu]);
}
- (void)applyStackParent:(SGRDropdownPanel *)parent child:(SGRDropdownPanel *)child offset:(CGFloat)offset rowAlpha:(CGFloat)rowAlpha {
    if (!self.usesHostedMorph || !parent || !child) return;
    [parent setStackDisplacement:offset];
    for (SGRDropdownPress *press in parent.allButtons) {
        UIMenuElement *item=press.element;
        if (item == child.menu || ([item isKindOfClass:UIMenu.class] &&
            [((UIMenu *)item).identifier isEqual:child.menu.identifier] && [item.title isEqual:child.menu.title])) {
            // A row returning to the parent is not a pressed control. A
            // cancelled UIKit touch can otherwise leave its grey overlay.
            [press setHighlighted:NO];
            [press.highlight.layer removeAllAnimations];
            press.highlight.alpha=0;
            press.alpha=rowAlpha; break;
        }
    }
}
- (void)restoreStackAppearance {
    if (!self.usesHostedMorph) return;
    for (NSUInteger i=1;i<self.panels.count;i++) {
        SGRDropdownPanel *child=self.panels[i];
        if (!child.waitingForDeferred) [self applyStackParent:self.panels[i-1] child:child offset:8 rowAlpha:0];
    }
}
- (void)outsideTapped:(UIControl *)outside event:(UIEvent *)event {
    // A moving panel takes no touches, so a tap on it lands here and is not a tap outside.
    CGPoint point = [[event touchesForView:outside].anyObject locationInView:self.root.view];
    if (!self.panels.lastObject.userInteractionEnabled)
        for (SGRDropdownPanel *panel in self.panels)
            if (panel.alpha > 0.01 && CGRectContainsPoint(panel.frame, point)) return;
    [self dismiss:nil];
}
- (void)backTapped { [self popMenu]; }
// Freeze the visible compositor pose before cancelling a finger's elastic
// return. Chrome must close from what is on screen, not the resting model.
- (void)freezeChromePose:(SGRDropdownPanel *)panel {
    CALayer *visible = (CALayer *)panel.layer.presentationLayer ?: panel.layer;
    CGAffineTransform pose = visible.affineTransform;
    CGFloat opacity = visible.opacity;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    [panel resetElastic];
    [panel.layer removeAllAnimations];
    panel.transform = pose;
    panel.alpha = opacity;
    panel.chromeAnimating = NO;
    [CATransaction commit];
}
- (void)normalizeChromeCollapsePose:(SGRDropdownPanel *)panel {
    if (panel.morphing) return; // common clock already owns the visible frame
    [self freezeChromePose:panel];
    CGRect frame = panel.frame;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    panel.transform = CGAffineTransformIdentity;
    panel.frame = frame;
    [CATransaction commit];
}
// Re-resolve the row after scrolling/deferred reloads, retaining the
// captured origin if the original row is no longer visible.
- (CGRect)chromeSourceForPanel:(SGRDropdownPanel *)panel over:(SGRDropdownPanel *)parent {
    if (!parent) {
        CGRect source = [self currentAnchorFrame];
        return CGRectIsEmpty(source) || CGRectIsInfinite(source) ? panel.chromeSource : source;
    }
    for (SGRDropdownPress *press in parent.allButtons) {
        UIMenuElement *item = press.element;
        if (item != panel.menu && (![item isKindOfClass:UIMenu.class] ||
            ![((UIMenu *)item).identifier isEqual:panel.menu.identifier] || ![item.title isEqual:panel.menu.title])) continue;
        CGRect row = [press convertRect:press.bounds toView:self.root.view];
        CGRect viewport = [parent.scroll convertRect:parent.scroll.bounds toView:self.root.view];
        CGRect visible = CGRectIntersection(row,viewport);
        if (!CGRectIsEmpty(visible) && !CGRectIsInfinite(visible)) return visible;
    }
    return !CGRectIsEmpty(panel.submenuSource) ? panel.submenuSource : panel.chromeSource;
}
- (void)popMenu {
    if (self.closing || self.popping) return;
    if (self.liveRowsBuilder || self.waitingForOwnedRows) { [self dismiss:nil]; return; }
    if (self.panels.count < 2) { [self dismiss:nil]; return; }
    self.popping = YES;
    SGRDropdownPanel *top = self.panels.lastObject;
    SGRDropdownPanel *under = self.panels[self.panels.count - 2];
    [top.resolution cancel];
    top.userInteractionEnabled = NO;
    if (self.chrome && self.usesHostedMorph) [self normalizeChromeCollapsePose:top];
    else if (self.chrome) [self freezeChromePose:top];
    else [top resetElastic];
    CGFloat parentOffset = under.stackOffset;
    [under resetElastic];
    if (self.usesHostedMorph) {
        CGRect source = self.chrome ? [self chromeSourceForPanel:top over:under] : top.submenuSource;
        for (SGRDropdownPress *press in under.allButtons) {
            UIMenuElement *item = press.element;
            if ([item isKindOfClass:UIMenu.class] && [((UIMenu *)item).identifier isEqual:top.menu.identifier] && [item.title isEqual:top.menu.title]) {
                // resetElastic above restores the logical, unscaled row.
                if (!self.chrome) source = [press convertRect:press.bounds toView:self.root.view];
                break;
            }
        }
        // Restore the receded parent before the first return frame; the
        // sampled destination is its final (unscaled) source row.
        [under setStackDisplacement:parentOffset];
        if ([self beginCollapse:top to:source popping:YES selection:nil]) return;
        [self applyStackParent:under child:top offset:0 rowAlpha:1];
    }
    [self finishPlayerMorph];
    CGRect chromeSource = self.chrome ? [self chromeSourceForPanel:top over:under] : CGRectZero;
    [UIView animateWithDuration:kSubmenuTime delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        top.alpha = 0;
        if (self.legacyMorph) {
            CGFloat h = MIN(64,top.bounds.size.height);
            CGFloat y = CGRectGetMinY(top.frame);
            top.bounds = CGRectMake(0,0,top.bounds.size.width*0.86,h);
            top.center = CGPointMake(CGRectGetMidX(under.frame),y+h/2);
            [top layoutIfNeeded];
        } else {
            top.transform = self.chrome ? chromeMenuTransform(top.bounds.size, top.center, chromeSource) : dropdownExitingTransform();
        }
        under.alpha = 1;
        under.transform = CGAffineTransformIdentity;
    } completion:^(__unused BOOL finished) {
        if (self.panels.lastObject == top) {
            [top.resolution cancel];
            [top removeFromSuperview];
            [self.panels removeLastObject];
            [self.menuIDs removeLastObject];
        }
        if (!self.closing) under.userInteractionEnabled = YES;
        self.popping = NO;
        if (self.chrome && !self.closing) [under settleElasticInteraction];
    }];
}
- (BOOL)usesHostedMorph {
    return self.legacyMorph || (self.chrome && !UIAccessibilityIsReduceMotionEnabled());
}
- (void)choose:(UIMenuElement *)element {
    if (self.closing || self.popping || self.hostedTransitioning || self.waitingForOwnedRows) return;
    [self clearSourceTouch];
    if ([element isKindOfClass:UIMenu.class]) { [self pushMenu:(UIMenu *)element title:element.title]; return; }
    if (dropdownAttributes(element) & (UIMenuElementAttributesDisabled | UIMenuElementAttributesHidden)) return;
    if (dropdownAttributes(element) & UIMenuElementAttributesKeepsMenuPresented) {
        SGRDropdownPerformAction(element);
        return;
    }
    if (self.legacyMorph && self.liveRowsBuilder && self.liveRowsSourceMenu &&
        [element isKindOfClass:UIAction.class] && [((UIAction *)element).identifier isEqualToString:SGRDropdownDJBackAction]) {
        // Unlike a selection, Back closes only the hidden native picker.
        SGRDropdownPerformAction(element);
        return;
    }
    if (self.legacyMorph && [element isKindOfClass:UIAction.class] &&
        ([((UIAction *)element).identifier isEqualToString:@"Vitrine.Dropdown.DJPreview"] ||
         [((UIAction *)element).identifier hasPrefix:SGRDropdownDJPreviewPrefix])) {
        // Preview is an independent action, not selection of a DJ voice.
        SGRDropdownPerformAction(element);
        return;
    }
    if (self.usesHostedMorph && self.panels.count && [element isKindOfClass:UIAction.class] &&
        ((self.panels.count == 1 && [((UIAction *)element).identifier isEqualToString:SGRDropdownSortAction]) ||
         (self.legacyMorph && [((UIAction *)element).identifier isEqualToString:SGRDropdownDJPickerAction]))) {
        // Unlike a normal row, Sort obtains another native list. Do not
        // collapse the source panel before that list has arrived.
        SGRDropdownPerformAction(element);
        if (!self.waitingForOwnedRows && !self.liveRowsBuilder) [self dismiss:nil];
        return;
    }
    if (self.usesHostedMorph && self.panels.count == 1 && [element isKindOfClass:UIAction.class] &&
        ([((UIAction *)element).identifier isEqualToString:SGRDropdownSpeedAction] ||
         [((UIAction *)element).identifier isEqualToString:SGRDropdownKaraokeAction] ||
         [((UIAction *)element).identifier isEqualToString:SGRDropdownLyricsAction])) {
        // These owned actions synchronously request hosted content. Reuse the
        // presentation before its finish callback destroys the original glass.
        sg_hostedTransition = self;
        SGRDropdownPerformAction(element);
        sg_hostedTransition = nil;
        if (self.embedded || self.liveRowsBuilder) return;
        [self dismiss:nil]; // action already fired; never fire it twice
        return;
    }
    [self dismiss:element];
}
// A deferred completion changes the existing panel's content in-place. The
// resolution belongs to that panel and is invalidated on update/dismiss/back;
// late callbacks must never reconstruct a dismissed or replaced menu.
- (void)loadMenu:(UIMenu *)menu intoPanel:(SGRDropdownPanel *)panel title:(NSString *)title maximum:(CGFloat)maximum {
    [panel.resolution cancel];
    SGRDropdownResolution *resolution = [[SGRDropdownResolution alloc] initWithMenu:menu];
    panel.resolution = resolution;
    [panel configure:[resolution snapshot] title:title maxHeight:maximum];
    __weak SGRDropdownPresentation *weakSelf = self;
    __weak SGRDropdownPanel *weakPanel = panel;
    __weak SGRDropdownResolution *weakResolution = resolution;
    resolution.didChange = ^(UIMenu *snapshot) {
        SGRDropdownPresentation *strongSelf = weakSelf;
        SGRDropdownPanel *livePanel = weakPanel;
        if (!strongSelf || !strongSelf.window || strongSelf.closing || !livePanel ||
            livePanel.resolution != weakResolution || ![strongSelf.panels containsObject:livePanel]) return;
        if (strongSelf.usesHostedMorph && strongSelf.embedded) return;
        BOOL interacting = NO;
        for (SGRDropdownPanel *other in strongSelf.panels) if ([other elasticInteractionActive]) { interacting=YES; break; }
        if (strongSelf.morphLink || interacting) {
            // Keep geometry stable while the live surface is moving. Rebuild
            // from the latest provider snapshot after the transition.
            livePanel.morphRefreshQueued = YES;
            return;
        }
        [livePanel resetElastic];
        CGPoint offset = livePanel.scroll.contentOffset;
        [livePanel configure:snapshot title:title maxHeight:maximum];
        [strongSelf reflowPanel:livePanel];
        [strongSelf restoreStackAppearance];
        // Deferred items should not flash a temporary Loading row when the
        // provider resolves within the short invisible preparation window.
        if (livePanel.waitingForDeferred && ![livePanel.resolution hasPending]) {
            livePanel.waitingForDeferred = NO;
            SGRDropdownPanel *under = nil;
            NSUInteger index = [strongSelf.panels indexOfObject:livePanel];
            if (index != NSNotFound && index > 0) under = strongSelf.panels[index-1];
            [strongSelf animatePanelAppearance:livePanel over:under];
        }
        CGFloat maxOffset = MAX(0, livePanel.scroll.contentSize.height - livePanel.bounds.size.height);
        livePanel.scroll.contentOffset = CGPointMake(offset.x, MIN(offset.y, maxOffset));
        [strongSelf refreshSourcePreview];
    };
}
// Home filter lives in Spotify's moving header. Resolve its CURRENT button
// origin in the overlay window on each data refresh; the generic origin is
// only a snapshot of the initial deferred (often one-row) menu.
- (CGFloat)homeFilterYForHeight:(CGFloat)height {
    // The Home filter can sit above the generic 62pt menu baseline.
    // Use its real frame, in the same root coordinates as the panel.
    CGFloat top = self.window.safeAreaInsets.top;
    CGFloat bottom = CGRectGetHeight(self.root.view.bounds) - self.window.safeAreaInsets.bottom - 12;
    CGFloat wanted = self.origin.origin.y;
    UIWindow *sourceWindow = self.anchor.window;
    if (sourceWindow) {
        CGRect inSourceWindow = [self.anchor convertRect:self.anchor.bounds toView:sourceWindow];
        CGRect inOverlay = [self.window convertRect:inSourceWindow fromWindow:sourceWindow];
        CGRect inRoot = [self.root.view convertRect:inOverlay fromView:self.window];
        if (!CGRectIsNull(inRoot) && !CGRectIsEmpty(inRoot) && !CGRectIsInfinite(inRoot))
            wanted = CGRectGetMinY(inRoot);
    }
    // Prefer exact top-edge alignment; only move up if the panel physically
    // cannot fit below the button within the safe viewport.
    CGFloat y = MIN(MAX(wanted, top), MAX(top, bottom - height));
    CGFloat scale = UIScreen.mainScreen.scale;
    return round(y * scale) / scale;
}
- (void)reflowPanel:(SGRDropdownPanel *)panel {
    if (panel == self.panels.firstObject && self.homeFilterAnchor) {
        CGFloat y = [self homeFilterYForHeight:panel.actualHeight];
        self.origin = CGRectMake(self.origin.origin.x, y, kWidth, panel.actualHeight);
        // `frame` is undefined under the opening scale transform. Configure
        // already set bounds: move only the center to prevent a reflow jump.
        panel.center = CGPointMake(CGRectGetMidX(self.origin), y + panel.actualHeight/2);
    } else {
        CGRect frame = panel.frame;
        frame.size.height = panel.actualHeight;
        if (self.legacyMorph) frame.origin.x=self.origin.origin.x;
        if (panel == self.panels.firstObject) {
            CGFloat top = MAX(62, self.window.safeAreaInsets.top);
            CGFloat bottom = CGRectGetHeight(self.window.bounds) - self.window.safeAreaInsets.bottom - 12;
            // Grow toward the top when async data arrives near the screen's foot;
            // do not hide actions outside the window or replay the opening motion.
            CGFloat y = MIN(self.origin.origin.y, MAX(top, bottom - panel.actualHeight));
            self.origin = CGRectMake(self.origin.origin.x, y, kWidth, panel.actualHeight);
            frame.origin.y = y;
        } else {
            frame.origin.y = [self submenuYForHeight:panel.actualHeight menu:panel.menu];
        }
        panel.frame = frame;
    }
    for (SGRDropdownPanel *other in self.panels) {
        if (other == panel || other == self.panels.firstObject || [other elasticInteractionActive]) continue;
        [other resetElastic];
        if (self.chrome) other.transform = CGAffineTransformIdentity;
        CGRect next = other.frame;
        if (self.usesHostedMorph) next.origin.x=self.origin.origin.x;
        next.origin.y = [self submenuYForHeight:other.actualHeight menu:other.menu];
        other.frame = next;
    }
}
- (void)pushMenu:(UIMenu *)menu title:(NSString *)title {
    if (self.closing || self.popping || self.panels.count >= 8) return;
    [self finishPlayerMorph];
    SGRDropdownPanel *parent = self.panels.lastObject;
    SGRDropdownPanel *panel = [[SGRDropdownPanel alloc] initWithFrame:CGRectZero];
    panel.isSubmenu = parent != nil;
    if (parent && !title.length)
        title = menu.title.length
            ? menu.title
            : NSLocalizedString(@"Back",nil);
    if ((self.legacyMorph || self.chrome) && parent) {
        for (SGRDropdownPress *press in parent.allButtons) {
            UIMenuElement *item = press.element;
            if (item == menu || ([item isKindOfClass:UIMenu.class] &&
                [((UIMenu *)item).identifier isEqual:menu.identifier] && [item.title isEqual:menu.title])) {
                panel.submenuSource = [press convertRect:press.bounds toView:self.root.view];
                break;
            }
        }
    }
    panel.homeFilterRoot = !parent && self.homeFilterAnchor;
    __weak SGRDropdownPresentation *weakSelf = self;
    panel.choose = ^(UIMenuElement *element) { [weakSelf choose:element]; };
    panel.back = ^{ [weakSelf popMenu]; };
    // The root retains its anchor. Submenus share a lower edge with the
    // reference's 520pt menu stack; shorter menus begin farther down while
    // long menus use the available height and scroll internally.
    CGFloat maximum = parent ? [self submenuAvailableHeight:menu] :
        MAX(1, CGRectGetHeight(self.root.view.bounds) - self.window.safeAreaInsets.bottom - 12
            - MAX(62, self.window.safeAreaInsets.top));
    [self loadMenu:menu intoPanel:panel title:title maximum:MIN(kPanelMaximum, maximum)];
    CGFloat y = parent ? [self submenuYForHeight:panel.actualHeight menu:panel.menu] : self.origin.origin.y;
    CGRect frame = CGRectMake(self.origin.origin.x, y, kWidth, panel.actualHeight);
    panel.frame = frame;
    if (self.legacyMorph || self.chrome) {
        CGRect a = [self currentAnchorFrame];
        // Use the actual originating button, not the panel's centre. More
        // inherits the same attached edge as its root presentation.
        BOOL validAnchor = !CGRectIsEmpty(a) && !CGRectIsNull(a) && !CGRectIsInfinite(a);
        CGFloat fx = validAnchor ? (CGRectGetMidX(a)-CGRectGetMinX(frame))/MAX(1,frame.size.width) : 1;
        CGFloat fy = (CGRectGetMidY(a)-CGRectGetMinY(frame))/MAX(1,frame.size.height);
        // The entire submenu stack shares the originating horizontal edge.
        // A missing anchor must not accidentally select the left edge.
        CGFloat anchorX = parent ? parent.elasticAnchor.x : (fx < 0.5 ? 0 : 1);
        panel.elasticAnchor = CGPointMake(anchorX, fy < 0.5 ? 0 : 1);
    }
    __weak SGRDropdownPanel *weakPanel=panel;
    panel.elasticSettled=^{
        SGRDropdownPresentation *owner=weakSelf; SGRDropdownPanel *live=weakPanel;
        if (!owner || !live || owner.closing || owner.morphLink || ![owner.panels containsObject:live]) return;
        for (SGRDropdownPanel *other in owner.panels) if ([other elasticInteractionActive]) return;
        [owner refreshContentSize:owner.embedded]; // a size that arrived under a finger
        if (owner.liveRowsPending) { [owner refreshLiveRows]; return; }
        UIMenu *pending=owner.morphPendingRoot; owner.morphPendingRoot=nil;
        if (pending) { [owner update:pending]; return; }
        for (SGRDropdownPanel *other in [owner.panels copy]) if (other.morphRefreshQueued) {
            other.morphRefreshQueued=NO;
            SGRDropdownResolution *resolution=other.resolution;
            if (resolution.didChange) resolution.didChange([resolution snapshot]);
        }
    };
    if (parent) parent.userInteractionEnabled = NO;
    [self.root.view addSubview:panel];
    [self.panels addObject:panel];
    panel.sourceContact = self.sourceTouch;
    if (panel.sourceContact) [panel.selectionFeedback prepare];
    [self.menuIDs addObject:menu.identifier ?: menu.title ?: @""];
    if (panel.homeFilterRoot) [self reflowPanel:panel];
    panel.alpha = 0;
    panel.transform = (self.legacyMorph || self.chrome) ? CGAffineTransformIdentity : dropdownEnteringTransform();
    panel.waitingForDeferred = YES;
    [panel.resolution begin];
    if (![panel.resolution hasPending]) {
        panel.waitingForDeferred = NO;
        if (!self.deferInitialOpen || parent) [self animatePanelAppearance:panel over:parent];
    } else {
        // Briefly hold the *whole* panel, not an empty or Loading shell.
        // A slow provider still gets an accessible loading state after 0.8s.
        __weak SGRDropdownPresentation *weakSelf = self;
        __weak SGRDropdownPanel *weakPanel = panel;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRDropdownPresentation *strongSelf = weakSelf;
            SGRDropdownPanel *livePanel = weakPanel;
            if (!strongSelf || !livePanel || strongSelf.closing || !strongSelf.window ||
                !livePanel.waitingForDeferred || ![strongSelf.panels containsObject:livePanel]) return;
            livePanel.waitingForDeferred = NO;
            SGRDropdownPanel *under = nil;
            NSUInteger index = [strongSelf.panels indexOfObject:livePanel];
            if (index != NSNotFound && index > 0) under = strongSelf.panels[index - 1];
            [strongSelf animatePanelAppearance:livePanel over:under];
        });
    }
}
- (void)animatePanelAppearance:(SGRDropdownPanel *)panel over:(SGRDropdownPanel *)parent {
    if ((self.closing && !self.morphReversing) || !self.window || ![self.panels containsObject:panel]) return;
    // Only the first reveal animates; deferred refreshes are in-place.
    // Chrome shares the geometry clock, never the optical material.
    if (self.usesHostedMorph) {
        if (self.morphPanel == panel && self.morphLink) return;
        [self finishPlayerMorph];
        CGRect target = panel.frame;
        CGRect source = target;
        if (self.chrome) {
            source = [self chromeSourceForPanel:panel over:parent];
            panel.chromeSource = source;
            if (parent) panel.submenuSource = source;
        } else if (parent) {
            // Grow from the selected row, never from the future header.
            source = panel.submenuSource;
            for (SGRDropdownPress *press in parent.allButtons) {
                UIMenuElement *item=press.element;
                if ([item isKindOfClass:UIMenu.class] && [((UIMenu *)item).identifier isEqual:panel.menu.identifier] && [item.title isEqual:panel.menu.title]) {
                    source=[press convertRect:press.bounds toView:self.root.view]; break;
                }
            }
            if (CGRectIsEmpty(source)) source = CGRectMake(CGRectGetMidX(parent.frame)-22,CGRectGetMidY(parent.frame)-22,44,44);
            panel.submenuSource = source;
        }
        else if (self.anchor.window) {
            [self captureAnchorVisual];
            source = [self currentAnchorFrame];
        }
        if (!CGRectIsEmpty(source) && !CGRectIsNull(source) && !CGRectIsInfinite(source) &&
            !CGRectEqualToRect(source, target)) {
            self.morphPanel = panel;
            self.morphFrom = source;
            self.morphTo = target;
            self.morphDuration = parent ? kPlayerMorphMore : (self.morphReversing ? 0.34 : kPlayerMorphOpen);
            self.morphFromParent = parent != nil;
            panel.transform = CGAffineTransformIdentity;
            // Construct the full-size glass once before the visible transition.
            // The layout at the small starting rect must not switch to a
            // different mesh family or trigger a costly first-frame build.
            [panel setNeedsLayout];
            [panel layoutIfNeeded];
            UIView *glass = objc_getAssociatedObject(panel, &kOwnedGlassKey);
            if (self.legacyMorph && [glass isKindOfClass:SGLegacyGlassView.class]) {
                panel.morphGlass = (SGLegacyGlassView *)glass;
                [panel.morphGlass layoutIfNeeded];
                panel.morphGlass.geometryTransitionActive = YES;
                {
                    NSMutableArray<NSValue *> *sizes = [NSMutableArray array];
                    NSMutableArray<NSNumber *> *radii = [NSMutableArray array];
                    NSMutableArray<NSNumber *> *amounts = [NSMutableArray array];
                    for (NSUInteger i = 0; i <= kPlayerMorphMeshSteps; i++) {
                        CGFloat t = (CGFloat)i/kPlayerMorphMeshSteps;
                        BOOL flight = !parent && !self.embedded;
                        CGFloat release = flight ? morphRelease(t) : morphGeometry(t);
                        CGFloat lens = parent ? dropdownSubmenuLens(t) : 1-release;
                        CGSize size = parent ? dropdownSubmenuFrame(source,target,t).size : (flight ? morphFlightFrame(source,target,t,release).size : morphRect(source,target,release).size);
                        [sizes addObject:[NSValue valueWithCGSize:size]];
                        [radii addObject:@(morphLensRadius(size,lens))];
                        [amounts addObject:@((parent ? 0.42 : 0.64)*lens)];
                    }
                    panel.morphGlass.geometryTransitionLensMultiplier = 1;
                    panel.morphGlass.geometryTransitionCompactGainReduction =
                        (!parent && !self.embedded) ? 0.95 : 0;
                    [panel.morphGlass prepareGeometryTransitionSizes:sizes radii:radii compactAmounts:amounts];
                    panel.morphGlass.geometryTransitionCompactGainReduction = 0;
                    panel.morphGlass.geometryTransitionLensMultiplier = 1;
                    [panel.morphGlass applyGeometryTransitionMeshAtIndex:self.morphReversing ? kPlayerMorphMeshSteps : 0];
                }
            }
            panel.softRootOptics = !parent && !self.embedded;
            panel.morphing = YES;
            panel.morphFinalSize = target.size;
            panel.morphLensAmount = parent ? dropdownSubmenuLens(0) : 1.0;
            panel.morphTintStep = -1;
            panel.userInteractionEnabled = NO;
            if (parent) {
                parent.alpha = 1;
                parent.userInteractionEnabled = NO;
                [self applyStackParent:parent child:panel offset:0 rowAlpha:1];
                [panel setSubmenuReveal:0 sourceHeight:source.size.height];
            }
            panel.scroll.alpha = parent || self.morphReversing ? 1 : 0;
            // Submenu never consumes the content mesh in its frame loop.
            // Do not allocate/probe 12 unused meshes before the first frame.
            if (!parent && self.legacyMorph) {
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                [panel preparePlayerContentMeshes];
                [panel applyPlayerContentLens:0 release:self.morphReversing ? 1 : 0];
                [CATransaction commit];
            }
            if (!parent && self.legacyMorph && !SGRReduceTransparency()) {
                // Blur just the existing content, never the live backdrop.
                // Same CAFilter approach as PlayerMotion; fail soft if absent.
                @try {
                    id filter = SGFilterOfType(@"gaussianBlur");
                    if (filter) {
                        NSNumber *initialBlur = self.morphReversing ? @0 : (parent ? @3 : @8);
                        [filter setValue:initialBlur forKey:@"inputRadius"];
                        panel.scroll.layer.filters = @[filter];
                        panel.morphContentBlurStep = self.morphReversing ? 0 : (parent ? 3 : 8);
                    }
                } @catch (NSException *exception) {
                    panel.scroll.layer.filters = nil;
                }
            }
            panel.scrollThumb.alpha = 0;
            // The root surface is visible at the anchor; a submenu first
            // hands off the visible source row before revealing its glass.
            panel.alpha = parent ? 0 : 1;
            panel.frame = self.morphReversing ? target : source;
            [panel setNeedsLayout];
            [panel layoutIfNeeded];
            if (!parent && self.legacyMorph) {
                [self prepareAnchorHandoff:panel];
                [self updateAnchorHandoff:panel amount:1];
            }

            self.morphLastFrame = 0;
            self.morphElapsed = 0;
            self.morphLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tickPlayerMorph:)];
            [self.morphLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            return;
        }
    }
    if (self.morphReversing) return;
    if (self.chrome) {
        panel.chromeSource = [self chromeSourceForPanel:panel over:parent];
        panel.chromeAnimating = YES;
        panel.userInteractionEnabled = NO;
        // Install the source pose before the first visible frame. Scaling
        // and translating in one compositor animation keeps the endpoint
        // independent of safe-area clamping and the submenu stack bottom.
        panel.transform = chromeMenuTransform(panel.bounds.size, panel.center, panel.chromeSource);
        if (parent) parent.alpha = 1;
    }
    [UIView animateWithDuration:parent ? kSubmenuTime : kOpenTime delay:0
          usingSpringWithDamping:0.88 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        panel.alpha = 1;
        panel.transform = CGAffineTransformIdentity;
        if (parent) parent.alpha = self.chrome ? 1 : 0.55;
    } completion:^(__unused BOOL finished) {
        if (self.chrome) {
            panel.chromeAnimating = NO;
            if (self.closing || self.popping || panel != self.panels.lastObject || !panel.window) return;
            if (self.embedded && panel == self.panels.firstObject) {
                self.embedded.view.alpha = 1;
                self.embedded.view.frame = panel.bounds;
                self.embedded.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            }
            panel.userInteractionEnabled = YES;
            [panel settleElasticInteraction];
        }
        if (self.chrome && parent && self.usesHostedMorph && panel == self.panels.lastObject)
            [self applyStackParent:parent child:panel offset:8 rowAlpha:0];
        [self refreshSourcePreview];
    }];
}
- (CGRect)currentAnchorFrame {
    UIView *visual = self.anchorVisual.window
        ? self.anchorVisual : self.anchor;

    UIWindow *sourceWindow = visual.window;

    if (!sourceWindow || !self.window)
        return CGRectZero;

    CGRect rect =
        [visual convertRect:visual.bounds toView:sourceWindow];

    return [self.root.view convertRect:
        [self.window convertRect:rect fromWindow:sourceWindow]
        fromView:self.window];
}
- (void)captureClosingStackBehind:(SGRDropdownPanel *)front {
    NSMutableArray *frames = [NSMutableArray array], *alphas = [NSMutableArray array], *contentAlphas = [NSMutableArray array];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (SGRDropdownPanel *parent in self.panels) {
        if (parent == front) break;
        CALayer *visible = parent.layer.presentationLayer ?: parent.layer;
        CGRect frame = visible.frame;
        CGFloat alpha = visible.opacity;
        CGFloat contentAlpha = (parent.scroll.layer.presentationLayer ?: parent.scroll.layer).opacity;
        if (CGRectIsEmpty(frame) || CGRectIsInfinite(frame) || CGRectIsNull(frame)) {
            frame = parent.frame; alpha = 0;
        }
        [frames addObject:[NSValue valueWithCGRect:frame]];
        [alphas addObject:@(alpha)]; [contentAlphas addObject:@(contentAlpha)];
        parent.userInteractionEnabled = NO;
        [parent.layer removeAllAnimations];
        parent.transform = dropdownStackClosingTransform(frame,parent.bounds.size,parent.center);
        parent.alpha = alpha;
        parent.scroll.alpha = contentAlpha;
        [parent hideScrollThumbImmediately];
    }
    [CATransaction commit];
    self.closeStackFrames = frames; self.closeStackAlphas = alphas; self.closeStackContentAlphas = contentAlphas;
}
- (void)applyClosingStackAtProgress:(CGFloat)t {
    NSUInteger count = MIN(self.closeStackFrames.count,self.panels.count);
    for (NSUInteger i=0;i<count;i++) {
        SGRDropdownPanel *parent = self.panels[i];
        // Same destination, geometry curve and clock as the closing front.
        // Text fades before the shrinking parent could become readable squash.
        CGRect pose = dropdownCollapseFrame(self.closeStackFrames[i].CGRectValue,self.morphTo,t,NO);
        parent.transform = dropdownStackClosingTransform(pose,parent.bounds.size,parent.center);
        parent.alpha = self.closeStackAlphas[i].doubleValue*dropdownStackClosingOpacity(t);
        parent.scroll.alpha = self.closeStackContentAlphas[i].doubleValue*(1-morphSmooth(t/0.43));
    }
}
- (BOOL)beginCollapse:(SGRDropdownPanel *)panel to:(CGRect)destination popping:(BOOL)popping selection:(UIMenuElement *)selection {
    if (!panel || CGRectIsEmpty(destination) || CGRectIsNull(destination) || CGRectIsInfinite(destination)) return NO;
    // Capture the actual model geometry before cancelling any active link.
    // In particular do not settle an interrupted open to its full-size end.
    CGRect from = panel.frame;
    CGFloat lens = panel.morphing ? panel.morphLensAmount : 0;
    CGFloat alpha = panel.alpha, contentAlpha = panel.scroll.alpha;
    // Fixed hosted controls take the reverse optical flight. Lyrics Source
    // is now an owned root row list; other adaptive hosted content and
    // ordinary submenu scrolling geometry retain their existing paths.
    self.closeHostedOptics = dropdownUsesHostedClose(popping,panel.isSubmenu,
        self.embedded != nil,self.embeddedFollowsContentSize,panel == self.panels.firstObject);
    BOOL reverseFlight = !popping && !panel.isSubmenu && (!self.embedded || self.closeHostedOptics);
    BOOL interrupted = reverseFlight && !self.embedded && self.morphLink && self.morphPanel == panel &&
        !self.morphReversing && !self.morphFromParent && !self.morphHosted;
    self.closeRootFlight = reverseFlight;
    self.closeRootStart = interrupted ? morphClamp(self.morphElapsed/MAX(0.001,self.morphDuration)) : 1;
    self.closeRootSettled = interrupted ? self.morphTo : from;
    [self.morphLink invalidate]; self.morphLink = nil;
    [self finishHostedOptics];
    [panel.morphOutgoingContent removeFromSuperview]; panel.morphOutgoingContent = nil;
    self.morphPanel = panel;
    self.morphReversing = YES; self.morphPopping = popping; self.morphFromParent = popping;
    self.reverseSelection = selection;
    self.morphFrom = from; self.morphTo = destination;
    self.closeStackFrames = nil; self.closeStackAlphas = nil; self.closeStackContentAlphas = nil;
    if (!popping && self.panels.count > 1 && panel == self.panels.lastObject)
        [self captureClosingStackBehind:panel];
    self.closeInitialLens = lens; self.closeInitialAlpha = alpha;
    self.closeInitialContentAlpha = contentAlpha;
    self.closeInitialSubmenuRowsAlpha = popping ? [panel submenuRowsOpacity] : 0;
    self.closeInitialParentOffset = 8;
    self.closeInitialParentRowAlpha = 0;
    if (self.chrome && popping && self.panels.count > 1) {
        SGRDropdownPanel *parent = self.panels[self.panels.count-2];
        self.closeInitialParentOffset = parent.stackOffset;
        for (SGRDropdownPress *press in parent.allButtons) {
            UIMenuElement *item = press.element;
            if (item == panel.menu || ([item isKindOfClass:UIMenu.class] &&
                [((UIMenu *)item).identifier isEqual:panel.menu.identifier] && [item.title isEqual:panel.menu.title])) {
                self.closeInitialParentRowAlpha = press.alpha;
                break;
            }
        }
    }
    self.closeHostedAlpha = self.embedded.view.alpha;
    // Opening optics have already been restored above. Never overwrite an
    // existing client filter or the accessibility solid-material fallback.
    self.closeHostedOwnBlur = self.legacyMorph && self.closeHostedOptics &&
        !SGRReduceTransparency() && !self.embedded.view.layer.filters.count;
    self.closeHostedBlurStep = -1;
    self.morphElapsed = 0; self.morphLastFrame = 0;
    self.morphDuration = popping ? kPlayerMorphMoreReturn : (panel.isSubmenu ? kPlayerMorphMoreDismiss :
        (reverseFlight ? MAX(0.12,0.34*self.closeRootStart) : 0.34));
    panel.userInteractionEnabled = NO;
    if (self.embedded) self.embedded.view.autoresizingMask = UIViewAutoresizingNone;
    if (!panel.morphing) panel.morphFinalSize = from.size;
    [panel setNeedsLayout]; [panel layoutIfNeeded];
    UIView *glass = objc_getAssociatedObject(panel,&kOwnedGlassKey);
    if (self.legacyMorph && [glass isKindOfClass:SGLegacyGlassView.class]) {
        panel.morphGlass = (SGLegacyGlassView *)glass;
        panel.morphGlass.geometryTransitionActive = YES;
        NSMutableArray *sizes = [NSMutableArray array], *radii = [NSMutableArray array], *amounts = [NSMutableArray array];
        for (NSUInteger i=0;i<=kPlayerMorphMeshSteps;i++) {
            CGFloat t=(CGFloat)i/kPlayerMorphMeshSteps;
            CGSize size = reverseFlight ?
                dropdownRootReverseFrame(destination,self.closeRootSettled,from,self.closeRootStart,t).size :
                dropdownCollapseFrame(from,destination,t,popping).size;
            CGFloat l = reverseFlight ? dropdownRootReverseLens(lens,self.closeRootStart,t) :
                dropdownCloseLens(lens,t,popping);
            [sizes addObject:[NSValue valueWithCGSize:size]];
            [radii addObject:@(morphLensRadius(size,l))]; [amounts addObject:@((popping ? 0.42 : 0.64)*l)];
        }
        panel.morphGlass.geometryTransitionLensMultiplier = 1;
        panel.morphGlass.geometryTransitionCompactGainReduction =
            (!panel.isSubmenu && (!self.embedded || self.closeHostedOptics)) ? 0.95 : 0;
        [panel.morphGlass prepareGeometryTransitionSizes:sizes radii:radii compactAmounts:amounts];
        panel.morphGlass.geometryTransitionCompactGainReduction = 0;
        panel.morphGlass.geometryTransitionLensMultiplier = 1;
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:0];
    }
    panel.softRootOptics = !panel.isSubmenu && (!self.embedded || self.closeHostedOptics);
    panel.morphTintStep = -1;
    panel.morphing = YES;
    panel.morphLensAmount = lens;
    if (self.legacyMorph && !popping && !self.closeHostedOptics && !panel.morphContentMeshes.count)
        [panel preparePlayerContentMeshes];

    if (!popping && self.legacyMorph) {
        [self prepareAnchorHandoff:panel];
        [self updateAnchorHandoff:panel amount:reverseFlight ?
            dropdownAnchorFaceOpacity(self.closeRootStart) : 0];
    }
    self.morphLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tickPlayerMorph:)];
    [self.morphLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return YES;
}
- (void)tickPlayerMorph:(CADisplayLink *)link {
    SGRDropdownPanel *panel = self.morphPanel;
    if (!panel || !self.window || (self.closing && !self.morphReversing)) { [self finishPlayerMorph]; return; }
    CFTimeInterval now = link.timestamp;
    NSTimeInterval delta = self.morphLastFrame > 0 ? MAX(0, now-self.morphLastFrame) : 0;
    // No 67ms jumps across the row handoff or the Home-style collapse.
    // Hosted settings keep their separate short transition budget.
    NSTimeInterval maxStep = self.morphHosted ? 1.0/15.0 : kPlayerRootMaxStep;
    self.morphElapsed += MIN(maxStep, delta);
    self.morphLastFrame = now;
    CGFloat progress = morphClamp(self.morphElapsed/self.morphDuration);
    CGFloat t = progress;
    if (self.morphReversing) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        panel.morphLensAmount = self.closeRootFlight ?
            dropdownRootReverseLens(self.closeInitialLens,self.closeRootStart,t) :
            dropdownCloseLens(self.closeInitialLens,t,self.morphPopping);
        panel.frame = self.closeRootFlight ?
            dropdownRootReverseFrame(self.morphTo,self.closeRootSettled,self.morphFrom,self.closeRootStart,t) :
            dropdownCollapseFrame(self.morphFrom,self.morphTo,t,self.morphPopping);
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:(NSUInteger)lround(t*kPlayerMorphMeshSteps)];
        if (!self.morphPopping) [self applyClosingStackAtProgress:t];
        // The row is already unpressed before it reaches the parent.
        // Crossfade the glass and the source row throughout the landing,
        // rather than leaving a bright grey capsule at the end.
        CGFloat landing=morphSmooth((t-0.76)/0.24);
        if (self.morphPopping) {
            CGFloat reveal=1-dropdownSubmenuReturnProgress(t);
            panel.scroll.alpha=self.closeInitialContentAlpha*(1-landing);
            CGFloat rows=self.closeInitialSubmenuRowsAlpha*(1-morphSmooth(t/0.40));
            [panel setSubmenuReveal:reveal sourceHeight:self.morphTo.size.height rowOpacity:rows];
            if (self.panels.count>1)
                [self applyStackParent:self.panels[self.panels.count-2] child:panel
                    offset:self.closeInitialParentOffset*reveal
                    rowAlpha:morphMix(self.closeInitialParentRowAlpha,1,landing)];
        } else if (!self.closeHostedOptics) {
            panel.scroll.alpha=self.closeInitialContentAlpha*(panel.liveSourceRows ?
                dropdownHostedCloseOpacity(t) : (1-morphSmooth(t/0.43)));
            if (self.legacyMorph) {
                [panel applyPlayerContentLens:panel.morphLensAmount release:1-panel.morphLensAmount];
                NSInteger blur=panel.liveSourceRows ? dropdownHostedCloseBlur(t) : (NSInteger)lround(7*morphSmooth(t/0.52));
                if (panel.morphContentBlurStep!=blur || !panel.scroll.layer.filters.count) {
                    panel.morphContentBlurStep=blur;
                    dropdownContentBlur(panel.scroll.layer,blur);
                }
            }
        }
        if (self.embedded && panel == self.panels.firstObject) {
            UIView *content = self.embedded.view;
            if (self.closeHostedOptics) {
                // The live glass is a sibling, so the content can soften
                // and disappear without fading the travelling material.
                NSInteger blur = dropdownHostedCloseBlur(t);
                if (self.closeHostedOwnBlur && blur != self.closeHostedBlurStep) {
                    dropdownContentBlur(content.layer,blur);
                    self.closeHostedBlurStep = blur;
                }
                content.alpha = self.closeHostedAlpha*dropdownHostedCloseOpacity(t);
            } else {
                content.alpha = self.closeHostedAlpha*(1-morphSmooth((t-0.10)/0.78));
            }
            content.center = CGPointMake(CGRectGetMidX(panel.bounds),CGRectGetMidY(panel.bounds));
        }
        BOOL handoff = !self.morphPopping &&
            self.anchorHandoffPanel == panel;

        CGFloat buttonReveal = self.closeRootFlight ?
            dropdownAnchorFaceOpacity(self.closeRootStart*(1-t)) :
            dropdownAnchorFaceOpacity(1-t);

        panel.alpha = self.morphPopping
            ? self.closeInitialAlpha*(self.chrome ? 1-landing : 1)
            : (handoff
                ? morphMix(self.closeInitialAlpha,1,buttonReveal)
                : self.closeInitialAlpha*
                    (1-morphSmooth((self.closeHostedOptics || panel.liveSourceRows) ? (t-0.90)/0.10 : (t-0.22)/0.78)));
        panel.scrollThumb.alpha = 0;
        [panel setNeedsLayout]; [panel layoutIfNeeded];

        if (self.morphPopping) {
            // Fade the dark material separately from the title.
            // The title continues moving into the original row.
            panel.morphGlass.alpha =
                1-morphSmooth((t-0.34)/0.53);
        } else if (handoff) {
            [self updateAnchorHandoff:panel amount:buttonReveal];
        }

        [CATransaction commit];
        if (!self.morphPopping && t >= 0.82 && SGRGlassGroupMenuOpen(self.anchor))
            SGRGlassGroupMenuTransition(self.anchor, NO, nil, YES);
        if (t >= 1) {
            if (self.morphPopping) {
                [self.morphLink invalidate]; self.morphLink = nil; self.morphPanel = nil;
                self.morphPopping = NO; self.morphReversing = NO;
                if (self.panels.count>1) [self applyStackParent:self.panels[self.panels.count-2] child:panel offset:0 rowAlpha:1];
                [panel removeFromSuperview];
                if (self.panels.lastObject == panel) { [self.panels removeLastObject]; [self.menuIDs removeLastObject]; }
                SGRDropdownPanel *under = self.panels.lastObject;
                under.alpha = 1; under.userInteractionEnabled = YES; self.popping = NO;
                UIMenu *pendingRoot = self.morphPendingRoot; self.morphPendingRoot = nil;
                if (pendingRoot) [self update:pendingRoot];
                for (SGRDropdownPanel *visible in [self.panels copy]) {
                    if (!visible.morphRefreshQueued) continue;
                    visible.morphRefreshQueued = NO;
                    SGRDropdownResolution *resolution = visible.resolution;
                    if (resolution.didChange) resolution.didChange([resolution snapshot]);
                }
            } else [self finishDismiss:self.reverseSelection];
        }
        return;
    }
    if (self.morphHosted) {
        CGFloat lens = self.legacyMorph ? dropdownHostedLens(t) : 0;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        panel.morphLensAmount = lens;
        panel.frame = morphRect(self.morphFrom,self.morphTo,morphSmooth(t));
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:(NSUInteger)lround(t*kPlayerMorphMeshSteps)];
        UIView *old = panel.morphOutgoingContent, *incoming = self.hostedIncoming;
        old.center = CGPointMake(CGRectGetMidX(panel.bounds),CGRectGetMidY(panel.bounds));
        incoming.center = CGPointMake(CGRectGetMidX(panel.bounds),CGRectGetMidY(panel.bounds));
        // Play the forward content curves backwards on DJ -> More, not
        // merely another forward crossfade with the two snapshots swapped.
        if (self.hostedReturning) {
            old.alpha = morphSmooth((1-t-0.16)/0.74);
            incoming.alpha = 1-morphSmooth((1-t)/0.58);
        } else {
            old.alpha = 1-morphSmooth(t/0.58);
            incoming.alpha = morphSmooth((t-0.16)/0.74);
        }
        NSInteger blur = (NSInteger)lround(7*lens);
        if (self.legacyMorph && panel.morphContentBlurStep != blur) {
            panel.morphContentBlurStep = blur;
            dropdownContentBlur(old.layer,blur);
            if (!self.hostedOriginalFilters.count) dropdownContentBlur(incoming.layer,blur);
        }
        NSInteger idx = (NSInteger)lround(lens*12);
        if (idx != self.hostedMeshIndex && self.hostedMeshes.count == 12) {
            @try {
                [incoming.layer setValue:idx ? self.hostedMeshes[(NSUInteger)idx-1] : self.hostedOriginalMesh forKey:@"meshTransform"];
                [old.layer setValue:idx ? self.hostedMeshes[(NSUInteger)idx-1] : nil forKey:@"meshTransform"];
                self.hostedMeshIndex = idx;
            } @catch (__unused NSException *exception) { self.hostedMeshes = nil; }
        }
        [panel setNeedsLayout]; [panel layoutIfNeeded];
        [CATransaction commit];
        if (t >= 1) {
            [self finishPlayerMorph];
        }
        return;
    }
    CGFloat g = morphGeometry(t);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // More uses row-anchored vertical expansion without the root preview.
    // Root grows into a rounded preview before lifting and squaring off.
    BOOL flight = !self.morphFromParent && !self.embedded;
    CGFloat unfold = self.morphFromParent ? morphClamp(dropdownSubmenuProgress(t)) : (flight ? morphRelease(t) : g);
    panel.morphLensAmount = self.morphFromParent ? dropdownSubmenuLens(t) : 1.0-unfold;
    if (!flight) {
        panel.frame = self.morphFromParent ? dropdownSubmenuFrame(self.morphFrom,self.morphTo,t) : morphRect(self.morphFrom, self.morphTo, g);
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:(NSUInteger)lround(t*kPlayerMorphMeshSteps)];
    } else {
        CGRect frame = morphFlightFrame(self.morphFrom, self.morphTo, t, unfold);
        // Keep the large rounded preview upright while the glass moves.
        panel.bounds = (CGRect){CGPointZero, frame.size};
        panel.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:(NSUInteger)lround(t*kPlayerMorphMeshSteps)];
    }
    {
        BOOL filtered = panel.scroll.layer.filters.count > 0;
        CGFloat launch = flight ? morphGeometry(t/kPlayerLaunchEnd) : g;
        panel.scroll.alpha = self.morphFromParent ? 1 :
            (filtered ? morphSmooth(t/0.24) * morphMix(0.88, 1, unfold) : morphSmooth((t-0.16)/0.58));
        if (self.morphFromParent && self.panels.count>1) {
            [panel setSubmenuReveal:unfold sourceHeight:self.morphFrom.size.height];
            CGFloat handoff=morphSmooth(t/0.23);
            panel.alpha=handoff;
            [self applyStackParent:self.panels[self.panels.count-2] child:panel offset:8*dropdownSubmenuProgress(t) rowAlpha:1-handoff];
        }
        // Softer centre and stronger rim displacement while the lens opens.
        // Remove all transforms on completion, including interrupted reveals.
        // The centre focuses ahead of the perimeter. Preserve the
        // edge stretch further into release instead of fading all optical
        // effects by the same linear factor.
        CGFloat edgeRelease = morphSmooth((unfold-0.18)/0.82);
        if (self.legacyMorph && !self.morphFromParent) [panel applyPlayerContentLens:launch*(1-edgeRelease) release:unfold];
        NSInteger blurStep = (NSInteger)lround((self.morphFromParent ? 3 : morphMix(8, 7, launch))*pow(1-unfold, 0.90));
        if (self.legacyMorph && filtered && panel.morphContentBlurStep != blurStep) {
            panel.morphContentBlurStep = blurStep;
            @try {
                [panel.scroll.layer setValue:@(blurStep) forKeyPath:@"filters.gaussianBlur.inputRadius"];
            } @catch (NSException *exception) {
                panel.scroll.layer.filters = nil;
            }
        }
    }
    if (self.embedded) {
        self.embedded.view.alpha = morphSmooth((t-0.18)/0.82);
        self.embedded.view.center = CGPointMake(CGRectGetMidX(panel.bounds),CGRectGetMidY(panel.bounds));
    }
    panel.morphOutgoingContent.alpha = 1-morphSmooth(t/0.30);
    panel.scrollThumb.alpha = 0;
    [panel setNeedsLayout];
    [panel layoutIfNeeded];

    if (!self.morphFromParent)
        [self updateAnchorHandoff:panel
            amount:dropdownAnchorFaceOpacity(t)];

    [CATransaction commit];
    if (progress >= 1) [self finishPlayerMorph];
}
- (void)finishPlayerMorph {
    [self.morphLink invalidate];
    self.morphLink = nil;
    SGRDropdownPanel *panel = self.morphPanel;
    if (!panel) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    panel.transform = CGAffineTransformIdentity;
    panel.frame = self.morphTo;
    panel.morphing = NO;
    panel.softRootOptics = NO;
    panel.hostedMorphOptics = NO;
    panel.morphLensAmount = 0;
    panel.morphTintStep = 0;
    panel.morphGlass.alpha = 1;
    panel.morphGlass.geometryTransitionActive = NO;
    panel.morphGlass = nil;

    if (self.anchorHandoffPanel == panel) {
        if (self.anchorHiddenByMorph) self.anchorVisual.layer.opacity = 0;
        self.anchorHandoffPanel = nil;
    }
    if (!self.chrome) {
        [panel restorePlayerContentMesh];
        [panel applyPlayerContentLens:0 release:1];
        panel.scroll.layer.filters = nil;
    }
    panel.alpha = 1;
    panel.scroll.alpha = 1;
    if (self.morphFromParent && self.usesHostedMorph) {
        [panel setSubmenuReveal:1 sourceHeight:self.morphFrom.size.height];
        [self restoreStackAppearance];
    }
    [panel hideScrollThumbImmediately];
    [self finishHostedOptics];
    self.morphPanel = nil;
    if (self.embedded) { self.embedded.view.alpha = 1; self.embedded.view.frame = panel.bounds;
        self.embedded.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; }
    [panel.morphOutgoingContent removeFromSuperview];
    panel.morphOutgoingContent = nil;
    panel.userInteractionEnabled = YES;
    [panel setNeedsLayout];
    [panel layoutIfNeeded];
    [CATransaction commit];
    UIMenu *pendingRoot = self.morphPendingRoot;
    self.morphPendingRoot = nil;
    if (self.closing || !self.window) return;
    // Also after an opening morph: its ticks undo a size that arrived meanwhile.
    [self refreshContentSize:self.embedded];
    if (self.liveRowsPending) [self refreshLiveRows];
    if (pendingRoot) [self update:pendingRoot];
    for (SGRDropdownPanel *visible in [self.panels copy]) {
        if (!visible.morphRefreshQueued) continue;
        visible.morphRefreshQueued = NO;
        SGRDropdownResolution *resolution = visible.resolution;
        if (resolution.didChange) resolution.didChange([resolution snapshot]);
    }
    // A held finger may already be over a row when the root finishes
    // opening. Re-evaluate without requiring another move event.
    [self refreshSourcePreview];
}
static UIMenu *matchingSubmenu(UIMenu *root, NSString *identifier) {
    for (UIMenuElement *element in root.children) {
        if (![element isKindOfClass:UIMenu.class]) continue;
        UIMenu *child = (UIMenu *)element;
        if ([child.identifier isEqualToString:identifier]) return child;
        UIMenu *nested = matchingSubmenu(child, identifier);
        if (nested) return nested;
    }
    return nil;
}
// A hosted lyrics source list is measured from the actual provider rows, not
// the 520pt menu-stack limit. The screen's safe viewport is the only cap;
// ordinary dropdown menus and embedded fixed-size controls retain their own
// existing limits.
- (CGRect)embeddedFrameForSize:(CGSize)size {
    CGFloat top = MAX(62, self.window.safeAreaInsets.top + 12);
    CGFloat bottom = CGRectGetHeight(self.root.view.bounds) - self.window.safeAreaInsets.bottom - 12;
    CGFloat available = MAX(1, bottom - top);
    CGFloat cap = self.embeddedFollowsContentSize ? available : MIN(kPanelMaximum, available);
    CGFloat height = MIN(MAX(1, size.height), cap);
    CGFloat width = MIN(MAX(200, size.width), MAX(1, CGRectGetWidth(self.root.view.bounds) - 24));
    CGFloat x = MAX(12, MIN(CGRectGetWidth(self.root.view.bounds) - width - 12,
                            CGRectGetMaxX(self.origin) - width));
    CGFloat y = MIN(MAX(top, CGRectGetMinY(self.origin)), MAX(top, bottom - height));
    return CGRectMake(x, y, width, height);
}
- (void)refreshContentSize:(UIViewController *)controller {
    if (self.hostedTransitioning || !self.embeddedFollowsContentSize || self.embedded != controller ||
        !self.window || self.closing || !self.panels.count) return;
    SGRDropdownPanel *panel = self.panels.firstObject;
    if ([panel elasticInteractionActive]) return;
    CGRect next = [self embeddedFrameForSize:controller.preferredContentSize];
    if (CGRectEqualToRect(next, panel.frame)) return;
    [panel resetElastic];
    [UIView animateWithDuration:0.18 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseInOut
                     animations:^{
        panel.frame = next;
        controller.view.frame = panel.bounds;
    } completion:nil];
}
- (void)finishHostedOptics {
    if (!self.morphHosted) return;
    UIView *incoming = self.hostedIncoming;
    incoming.layer.filters = self.hostedOriginalFilters;
    if (self.hostedMeshProbed) {
        @try { [incoming.layer setValue:self.hostedOriginalMesh forKey:@"meshTransform"]; } @catch (__unused NSException *exception) {}
    }
    self.hostedMeshProbed = NO;
    incoming.autoresizingMask = incoming == self.morphPanel.scroll ? UIViewAutoresizingNone :
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.morphPanel.morphOutgoingContent removeFromSuperview];
    self.hostedIncoming = nil; self.hostedMeshes = nil; self.hostedOriginalMesh = nil;
    self.hostedOriginalFilters = nil; self.morphHosted = NO; self.hostedTransitioning = NO; self.hostedReturning = NO;
}
- (BOOL)transitionToContent:(UIViewController *)controller preferredSize:(CGSize)size expanding:(BOOL)expanding {
    if (!self.usesHostedMorph || self.closing || self.embedded || !self.window || !controller || self.panels.count != 1) return NO;
    [self finishPlayerMorph];
    SGRDropdownPanel *panel = self.panels.firstObject;
    [panel resetElastic]; [panel.resolution cancel];
    panel.userInteractionEnabled = NO;
    self.hostedTransitioning = YES;
    CGRect from = panel.frame;
    UIView *old = [panel.scroll snapshotViewAfterScreenUpdates:NO];
    old.frame = panel.bounds; old.userInteractionEnabled = NO;
    if (old) [panel addSubview:old];
    panel.morphOutgoingContent = old;
    UIView *content = controller.view;
    CGSize measured = controller.preferredContentSize;
    if (measured.width <= 0) measured.width = size.width;
    if (measured.height <= 0) measured.height = size.height;
    CGRect target = [self embeddedFrameForSize:measured];
    self.embedded = controller; self.embeddedFollowsContentSize = expanding;
    panel.scroll.hidden = YES; panel.scrollThumb.hidden = YES;
    [self.root addChildViewController:controller];
    content.bounds = (CGRect){CGPointZero,target.size};
    content.center = CGPointMake(CGRectGetMidX(panel.bounds),CGRectGetMidY(panel.bounds));
    content.autoresizingMask = UIViewAutoresizingNone;
    content.backgroundColor = UIColor.clearColor; content.alpha = 0;
    [panel addSubview:content]; [controller didMoveToParentViewController:self.root];
    [content layoutIfNeeded];
    [self beginHostedTransitionForPanel:panel from:from target:target content:content];
    return YES;
}
- (void)beginHostedTransitionForPanel:(SGRDropdownPanel *)panel from:(CGRect)from target:(CGRect)target content:(UIView *)content {
    self.hostedIncoming = content;
    self.hostedOriginalFilters = content.layer.filters;
    self.hostedMeshIndex = -1;
    if (self.legacyMorph && !SGRReduceTransparency() && [content.layer respondsToSelector:NSSelectorFromString(@"setMeshTransform:")]) {
        @try {
            self.hostedOriginalMesh = [content.layer valueForKey:@"meshTransform"];
            self.hostedMeshProbed = YES;
            NSMutableArray *meshes = [NSMutableArray array];
            for (NSUInteger i=1;i<=12;i++) {
                id mesh = SGLegacyPlayerContentMesh((CGFloat)i/12);
                if (!mesh) break;
                [meshes addObject:mesh];
            }
            if (meshes.count == 12) self.hostedMeshes = meshes;
        } @catch (__unused NSException *exception) { self.hostedMeshes = nil; }
    }
    self.morphPanel = panel; self.morphFrom = from; self.morphTo = target;
    self.morphHosted = YES; self.morphFromParent = NO;
    panel.hostedMorphOptics = self.legacyMorph;
    self.morphDuration = 0.26; self.morphElapsed = 0; self.morphLastFrame = 0;
    UIView *glass = objc_getAssociatedObject(panel,&kOwnedGlassKey);
    if ([glass isKindOfClass:SGLegacyGlassView.class]) {
        panel.morphGlass = (SGLegacyGlassView *)glass;
        panel.morphGlass.geometryTransitionActive = YES;
        NSMutableArray *sizes = [NSMutableArray array], *radii = [NSMutableArray array], *amounts = [NSMutableArray array];
        for (NSUInteger i=0;i<=kPlayerMorphMeshSteps;i++) {
            CGFloat t = (CGFloat)i/kPlayerMorphMeshSteps, lens = dropdownHostedLens(t);
            CGSize size = morphRect(from,target,morphSmooth(t)).size;
            [sizes addObject:[NSValue valueWithCGSize:size]];
            [radii addObject:@(morphLensRadius(size,lens))]; [amounts addObject:@(0.42*lens)];
        }
        [panel.morphGlass prepareGeometryTransitionSizes:sizes radii:radii compactAmounts:amounts];
        [panel.morphGlass applyGeometryTransitionMeshAtIndex:0];
    }
    panel.morphing = YES; panel.morphFinalSize = target.size; panel.morphLensAmount = 0;
    panel.morphContentBlurStep = -1;
    self.morphLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tickPlayerMorph:)];
    [self.morphLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
// Reuse the existing root panel and its real controls, not a second table or
// a second glass surface. Provider replies are deferred while a finger owns
// the rows so a late answer cannot move a different action under that finger.
- (CGRect)configureLiveRows:(UIMenu *)menu inPanel:(SGRDropdownPanel *)panel {
    CGFloat top = MAX(62, self.window.safeAreaInsets.top+12);
    CGFloat bottom = CGRectGetHeight(self.root.view.bounds)-self.window.safeAreaInsets.bottom-12;
    // A hosted picker in More retains the submenu stack’s lower edge.
    CGFloat maximum = panel.isSubmenu ? [self submenuAvailableHeight:menu] : MAX(1,bottom-top);
    [panel configure:menu title:nil maxHeight:maximum];
    CGFloat y = panel.isSubmenu ? [self submenuYForHeight:panel.actualHeight menu:menu] :
        MIN(MAX(top,CGRectGetMinY(self.origin)), MAX(top,bottom-panel.actualHeight));
    return CGRectMake(CGRectGetMinX(self.origin),y,kWidth,panel.actualHeight);
}
- (BOOL)transitionToLiveRows:(UIMenu *(^)(void))builder notification:(NSNotificationName)name object:(id)object {
    if (!self.usesHostedMorph || self.closing || self.embedded || self.liveRowsBuilder || !self.window || !self.panels.count ||
        (self.panels.count > 1 && !self.waitingForOwnedRows) || !builder) return NO;
    UIMenu *menu = builder();
    if (!menu) return NO;
    [self finishPlayerMorph];
    // The real More glass stays alive; no promotion of the picker to the root.
    SGRDropdownPanel *panel = self.panels.lastObject;
    [panel resetElastic]; [panel.resolution cancel]; panel.resolution = nil;
    panel.userInteractionEnabled = NO;
    self.hostedTransitioning = YES;
    BOOL ownedRows = self.waitingForOwnedRows;
    // Only the DJ picker advertises this explicit hosted Back action.
    BOOL djBack = NO;
    for (UIMenuElement *group in menu.children) {
        if (![group isKindOfClass:UIMenu.class]) continue;
        for (UIMenuElement *item in ((UIMenu *)group).children)
            if ([item isKindOfClass:UIAction.class] && [((UIAction *)item).identifier isEqualToString:SGRDropdownDJBackAction]) djBack = YES;
    }
    if (ownedRows && djBack && panel.isSubmenu && [panel.menu.identifier isEqualToString:@"com.vitrine.systemmenu.more"]) {
        self.liveRowsSourceMenu = panel.menu;
        self.liveRowsSourceFrame = panel.frame;
        self.liveRowsSourceOffset = panel.scroll.contentOffset;
    }
    self.liveRowsBuilder = builder;
    self.waitingForOwnedRows = NO;
    self.morphPendingRoot = nil;
    CGRect from = panel.frame;
    UIView *old = [panel.scroll snapshotViewAfterScreenUpdates:NO];
    old.frame = panel.bounds; old.userInteractionEnabled = NO;
    if (old) [panel addSubview:old];
    panel.morphOutgoingContent = old;
    panel.liveSourceRows = !ownedRows; // Sort keeps the standalone list geometry.
    CGRect target = [self configureLiveRows:menu inPanel:panel];
    panel.frame = from;
    panel.scroll.contentOffset = CGPointZero;
    panel.scroll.alpha = 0;
    panel.scroll.frame = (CGRect){CGPointZero,target.size};
    [self beginHostedTransitionForPanel:panel from:from target:target content:panel.scroll];
    __weak SGRDropdownPresentation *weakSelf = self;
    self.liveRowsObserver = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (object && ![note.object isEqual:object]) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refreshLiveRows]; });
    }];
    return YES;
}
- (BOOL)returnHostedRows {
    if (self.closing || self.popping || self.hostedTransitioning || !self.window ||
        !self.liveRowsBuilder || !self.liveRowsSourceMenu || self.panels.count < 2) return NO;
    [self finishPlayerMorph];
    SGRDropdownPanel *panel = self.panels.lastObject;
    [panel resetElastic];
    [self clearSourceTouch];
    panel.userInteractionEnabled = NO;
    self.hostedTransitioning = YES;
    // Invalidate provider refreshes before rebuilding More. Late preview
    // replies must never replace it with DJ rows again.
    if (self.liveRowsObserver) [NSNotificationCenter.defaultCenter removeObserver:self.liveRowsObserver];
    self.liveRowsObserver = nil; self.liveRowsBuilder = nil; self.liveRowsPending = NO;
    self.morphPendingRoot = nil;
    CGRect from = panel.frame;
    UIView *old = [panel.scroll snapshotViewAfterScreenUpdates:NO];
    old.frame = panel.bounds; old.userInteractionEnabled = NO;
    if (old) [panel addSubview:old];
    panel.morphOutgoingContent = old;
    UIMenu *menu = self.liveRowsSourceMenu;
    CGRect target = self.liveRowsSourceFrame;
    CGPoint offset = self.liveRowsSourceOffset;
    self.liveRowsSourceMenu = nil;
    panel.liveSourceRows = NO;
    [self loadMenu:menu intoPanel:panel title:menu.title maximum:MIN(kPanelMaximum, [self submenuAvailableHeight:menu])];
    // Reuse the original logical frame; if safe geometry has changed,
    // remeasure using the normal submenu layout rather than the root.
    target.size.height = panel.actualHeight;
    target.origin.y = [self submenuYForHeight:panel.actualHeight menu:menu];
    target.origin.x = CGRectGetMinX(self.origin);
    panel.frame = target;
    [panel layoutIfNeeded];
    panel.frame = from;
    panel.scroll.frame = (CGRect){CGPointZero,target.size};
    CGFloat limit = MAX(0,panel.scroll.contentSize.height-panel.scroll.bounds.size.height);
    panel.scroll.contentOffset = CGPointMake(offset.x,MIN(MAX(0,offset.y),limit));
    panel.scroll.alpha = 0;
    self.hostedReturning = YES;
    [self beginHostedTransitionForPanel:panel from:from target:target content:panel.scroll];
    [panel.resolution begin];
    [self restoreStackAppearance];
    return YES;
}
- (void)refreshLiveRows {
    if (!self.liveRowsBuilder || self.closing || !self.window) return;
    SGRDropdownPanel *panel = self.panels.lastObject;
    if (self.morphLink || self.hostedTransitioning || self.sourceTouch || [panel elasticInteractionActive]) {
        self.liveRowsPending = YES;
        return;
    }
    self.liveRowsPending = NO;
    UIMenu *menu = self.liveRowsBuilder();
    if (!menu) return;
    CGPoint offset = panel.scroll.contentOffset;
    CGRect next = [self configureLiveRows:menu inPanel:panel];
    panel.frame = next;
    [panel layoutIfNeeded];
    CGFloat limit = MAX(0,panel.scroll.contentSize.height-panel.scroll.bounds.size.height);
    panel.scroll.contentOffset = CGPointMake(0,MIN(MAX(0,offset.y),limit));
}
- (void)showContent:(UIViewController *)controller preferredSize:(CGSize)size expanding:(BOOL)expanding {
    if (!controller || !self.window || !self.panels.count) return;
    [self finishPlayerMorph];
    SGRDropdownPanel *panel = self.panels.firstObject;
    panel.scroll.hidden = YES;
    // Accessing the view runs viewDidLoad: the lyrics provider can rebuild the
    // table and replace the temporary 200pt preferred size before first reveal.
    UIView *contentView = controller.view;
    CGSize measured = controller.preferredContentSize;
    if (measured.width <= 0) measured.width = size.width;
    if (measured.height <= 0) measured.height = size.height;
    self.embeddedFollowsContentSize = expanding;
    self.embedded = controller;
    panel.frame = [self embeddedFrameForSize:measured];
    [self.root addChildViewController:controller];
    contentView.frame = panel.bounds;
    contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    contentView.backgroundColor = UIColor.clearColor;
    [panel addSubview:contentView];
    [controller didMoveToParentViewController:self.root];
    [panel.layer removeAllAnimations];
    panel.alpha = 0;
    if (self.usesHostedMorph) {
        panel.transform = CGAffineTransformIdentity;
        contentView.alpha = 0;
        contentView.autoresizingMask = UIViewAutoresizingNone;
        [self animatePanelAppearance:panel over:nil];
        return;
    }
    if (self.chrome) {
        [self animatePanelAppearance:panel over:nil];
        return;
    }
    panel.transform = dropdownEnteringTransform();
    [UIView animateWithDuration:kOpenTime delay:0
          usingSpringWithDamping:0.88 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        panel.alpha = 1;
        panel.transform = CGAffineTransformIdentity;
    } completion:nil];
}
- (void)update:(UIMenu *)menu {
    if (!menu || !self.window || self.closing || self.popping || self.waitingForOwnedRows || self.liveRowsBuilder || (self.usesHostedMorph && self.embedded)) return;
    if (self.morphLink) { self.morphPendingRoot = menu; return; }
    for (SGRDropdownPanel *panel in self.panels) if ([panel elasticInteractionActive]) { self.morphPendingRoot=menu; return; }
    for (SGRDropdownPanel *panel in self.panels) [panel resetElastic];
    self.rootMenu = menu;
    SGRDropdownPanel *first = self.panels.firstObject;
    CGPoint offset = first.scroll.contentOffset;
    CGFloat bottom = CGRectGetHeight(self.window.bounds) - self.window.safeAreaInsets.bottom - 12;
    [self loadMenu:menu intoPanel:first title:nil maximum:MIN(kPanelMaximum, MAX(1, bottom-self.origin.origin.y))];
    [first.resolution begin];
    if (self.homeFilterAnchor) [self reflowPanel:first];
    else first.frame = CGRectMake(self.origin.origin.x, self.origin.origin.y, kWidth, first.actualHeight);
    first.scroll.contentOffset = offset;
    if (self.panels.count < 2) { [self refreshSourcePreview]; return; }
    for (NSUInteger i=1; i<self.panels.count; ++i) {
        UIMenu *sub = matchingSubmenu(menu, self.menuIDs[i]);
        if (!sub) continue;
        SGRDropdownPanel *panel = self.panels[i];
        CGPoint prior = panel.scroll.contentOffset;
        [self loadMenu:sub intoPanel:panel title:sub.title maximum:MIN(kPanelMaximum, [self submenuAvailableHeight:sub])];
        [panel.resolution begin];
        if (self.chrome) panel.transform = CGAffineTransformIdentity;
        CGRect frame = panel.frame;
        if (self.usesHostedMorph) frame.origin.x=self.origin.origin.x;
        frame.origin.y = [self submenuYForHeight:panel.actualHeight menu:panel.menu];
        frame.size.height = panel.actualHeight;
        panel.frame = frame;
        panel.scroll.contentOffset = prior;
    }
    [self restoreStackAppearance];
    [self refreshSourcePreview];
}
- (void)finishDismiss:(UIMenuElement *)element {
    BOOL animateGroupReturn = self.closing;
    self.closing = YES;
    [self clearSourceTouch];
    self.reverseSelection = nil;
    if (self.liveRowsObserver) [NSNotificationCenter.defaultCenter removeObserver:self.liveRowsObserver];
    self.liveRowsObserver = nil; self.liveRowsBuilder = nil; self.liveRowsPending = NO; self.liveRowsSourceMenu = nil;
    // Atomically hand the last compact lens back to the real button.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.window.hidden = YES;
    [self restoreAnchorHandoff];
    [CATransaction commit];
    SGRGlassGroupMenuTransition(self.anchor, NO, nil, animateGroupReturn);
    [self.morphLink invalidate]; self.morphLink = nil;
    [self finishHostedOptics];
    // This filter belongs only to the closing fixed content. The panel can
    // be dismissed early if another dropdown replaces it.
    if (self.closeHostedOwnBlur) self.embedded.view.layer.filters = nil;
    self.closeHostedOwnBlur = NO;
    self.closeHostedOptics = NO;
    self.closeStackFrames = nil; self.closeStackAlphas = nil; self.closeStackContentAlphas = nil;
    self.morphPanel = nil;
    self.morphReversing = NO; self.morphPopping = NO;
    if (!self.window) return;
    SGRDropdownFinish finish = self.finish;
    self.finish = nil;
    self.window.hidden = YES;
    self.window.rootViewController = nil;
    self.window = nil;
    for (SGRDropdownPanel *panel in self.panels) [panel.resolution cancel];
    [self.panels removeAllObjects];
    self.root = nil;
    if (finish) finish(element);
}
- (void)dismiss:(UIMenuElement *)element {
    if (!self.window || self.closing) return;
    self.closing = YES;
    [self clearSourceTouch];
    for (SGRDropdownPanel *panel in self.panels) [panel.resolution cancel];
    UIView *surface = self.root.view;
    surface.userInteractionEnabled = NO;
    if (self.usesHostedMorph && self.panels.count &&
        (self.anchor.window || self.anchorVisual.window)) {

        if (self.legacyMorph) [self captureAnchorVisual];
        SGRDropdownPanel *front = self.panels.lastObject;
        if (self.chrome) [self normalizeChromeCollapsePose:front];
        else [front resetElastic];
        // beginCollapse captures all visible ancestors and advances them on
        // the front's display link, rather than a separate 200ms fade.
        if ([self beginCollapse:front to:[self currentAnchorFrame] popping:NO selection:element]) return;
    }
    [self finishPlayerMorph];
    CGRect chromeSource = CGRectZero;
    if (self.chrome) {
        chromeSource = [self chromeSourceForPanel:self.panels.firstObject over:nil];
        for (SGRDropdownPanel *panel in self.panels) [self freezeChromePose:panel];
    }
    [UIView animateWithDuration:kDismissTime delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        surface.alpha = 0;
        for (SGRDropdownPanel *panel in self.panels) {
            panel.alpha = 0;
            panel.transform = self.chrome ? chromeMenuTransform(panel.bounds.size, panel.center, chromeSource) : dropdownExitingTransform();
        }
    } completion:^(__unused BOOL finished) { [self finishDismiss:element]; }];
}
@end

static SGRDropdownPresentation *sg_currentDropdown;
static BOOL sgrDropdownPresentInternal(UIView *anchor, UIMenu *menu, SGRDropdownFinish finished, BOOL hosted) {
    if (!anchor.window || !menu) return NO;
    // If Spotify supplied a responder-chain or pre-hook provider with no
    // accessible block, never steal the native presentation and show a blank.
    if (!SGRDropdownDeferredMenuSupported(menu)) return NO;
    if (sg_currentDropdown) {
        if (sg_currentDropdown.anchor == anchor && sg_currentDropdown.window && !sg_currentDropdown.closing) return YES;
        // Replacing an existing menu is immediate: no dying overlay above the
        // next window, and no delayed callback into a new menu session.
        [sg_currentDropdown finishDismiss:nil];
        sg_currentDropdown = nil;
    }
    SGRDropdownPresentation *showing = [SGRDropdownPresentation new];
    showing.deferInitialOpen = hosted && SGBelowiOS26() && (!SGUseLegacyGlass() || !UIAccessibilityIsReduceMotionEnabled());
    __weak SGRDropdownPresentation *weakShowing = showing;
    if (![showing start:menu from:anchor finish:^(UIMenuElement *element) {
        if (sg_currentDropdown == weakShowing) sg_currentDropdown = nil;
        if (finished) finished(element);
    }]) return NO;
    sg_currentDropdown = showing;
    return YES;
}
BOOL SGRDropdownPresent(UIView *anchor, UIMenu *menu, SGRDropdownFinish finished) {
    return sgrDropdownPresentInternal(anchor,menu,finished,NO);
}
void SGRDropdownUpdate(UIView *anchor, UIMenu *menu) {
    if (sg_currentDropdown.anchor == anchor && SGRDropdownDeferredMenuSupported(menu))
        [sg_currentDropdown update:menu];
}
BOOL SGRDropdownIsPresentingFrom(UIView *anchor) {
    return anchor && sg_currentDropdown.anchor == anchor && sg_currentDropdown.window;
}
void SGRDropdownDismissFrom(UIView *anchor) {
    if (anchor && sg_currentDropdown.anchor == anchor) [sg_currentDropdown dismiss:nil];
}
void SGRDropdownDismissHosted(UIViewController *content) {
    if (content && sg_currentDropdown.embedded == content) [sg_currentDropdown dismiss:nil];
}
void SGRDropdownBeginSourceTouch(UIView *anchor, UITouch *touch) {
    if (anchor && sg_currentDropdown.anchor == anchor)
        [sg_currentDropdown beginSourceTouch:touch];
}
void SGRDropdownWillDispatchEvent(UIEvent *event) {
    sg_dropdownOpeningTouch = nil;
    if (event.type != UIEventTypeTouches || !SGBelowiOS26() || !SGRedesignedUI()) return;
    NSSet<UITouch *> *touches = event.allTouches;
    // Do not turn a second finger into a command on behalf of the first.
    if (touches.count != 1) {
        if (touches.count > 1 && sg_currentDropdown.sourceTouch)
            [sg_currentDropdown clearSourceTouch];
        return;
    }
    UITouch *touch = touches.anyObject;
    if (touch.phase == UITouchPhaseBegan) {
        if (sg_currentDropdown.sourceTouch != touch && sg_currentDropdown.sourceTouchWindow)
            [sg_currentDropdown clearSourceTouch];
        sg_dropdownOpeningTouch = touch;
    } else {
        // Actual event phases only: a UIControl may receive a synthetic
        // cancellation when the source becomes invisible, while this
        // physical contact is still down in the application's event stream.
        [sg_currentDropdown continueSourceTouch:touch phase:touch.phase];
    }
}
void SGRDropdownDidDispatchEvent(void) { sg_dropdownOpeningTouch = nil; }
void SGRDropdownCancelSourceTouch(void) {
    sg_dropdownOpeningTouch = nil;
    [sg_currentDropdown clearSourceTouch];
}

static BOOL sgrDropdownPresentHostedContent(UIView *anchor, UIViewController *content,
                                            CGSize preferredSize, BOOL expanding) {
    if (!anchor.window || !content) return NO;
    if (sg_hostedTransition && sg_hostedTransition == sg_currentDropdown &&
        [sg_currentDropdown transitionToContent:content preferredSize:preferredSize expanding:expanding]) return YES;
    if (sg_currentDropdown) {
        [sg_currentDropdown finishDismiss:nil];
        sg_currentDropdown = nil;
    }
    UIMenu *empty = [UIMenu menuWithChildren:@[]];
    if (!sgrDropdownPresentInternal(anchor, empty, nil, YES)) return NO;
    [sg_currentDropdown showContent:content preferredSize:preferredSize expanding:expanding];
    return YES;
}
BOOL SGRDropdownPresentContent(UIView *anchor, UIViewController *content, CGSize preferredSize) {
    return sgrDropdownPresentHostedContent(anchor, content, preferredSize, NO);
}
BOOL SGRDropdownPresentLiveRows(UIView *anchor, UIMenu *(^builder)(void), NSNotificationName name, id object) {
    // PlayerMenu passes Spotify's button; the actual dropdown anchor is its
    // SGRMenuFront overlay (a child), not the source button itself.
    return anchor.window && sg_hostedTransition && sg_hostedTransition == sg_currentDropdown &&
        sg_currentDropdown.anchor.window == anchor.window &&
        (sg_currentDropdown.anchor == anchor || [sg_currentDropdown.anchor isDescendantOfView:anchor]) &&
        [sg_currentDropdown transitionToLiveRows:builder notification:name object:object];
}
BOOL SGRDropdownHoldForRows(UIView *anchor) {
    SGRDropdownPresentation *live = sg_currentDropdown;
    if (!anchor.window || live.anchor != anchor || !live.usesHostedMorph || live.closing || live.popping ||
        !live.panels.count || live.liveRowsBuilder || live.embedded || live.waitingForOwnedRows) return NO;
    [live finishPlayerMorph];
    live.waitingForOwnedRows = YES;
    live.panels.lastObject.userInteractionEnabled = NO;
    return YES;
}
BOOL SGRDropdownMorphToRows(UIView *anchor, UIMenu *(^builder)(void), NSNotificationName name, id object) {
    SGRDropdownPresentation *live = sg_currentDropdown;
    return anchor.window && live.anchor == anchor && live.waitingForOwnedRows &&
        [live transitionToLiveRows:builder notification:name object:object];
}
BOOL SGRDropdownReturnHostedRows(UIView *anchor) {
    SGRDropdownPresentation *live = sg_currentDropdown;
    return anchor.window && live.anchor == anchor && [live returnHostedRows];
}
BOOL SGRDropdownPresentAdaptiveContent(UIView *anchor, UIViewController *content, CGSize preferredSize) {
    return sgrDropdownPresentHostedContent(anchor, content, preferredSize, YES);
}
void SGRDropdownRefreshContentSize(UIViewController *content) {
    [sg_currentDropdown refreshContentSize:content];
}
