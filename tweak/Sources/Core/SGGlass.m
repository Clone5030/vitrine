#import "SGGlass.h"
#import "SGPrefs.h"
#import "SGRuntime.h"
#import "SGUIMode.h"

// +effectWithStyle: is the only initializer UIGlassEffect has; a bare -init leaves the material
// unresolved and the pane renders as a plain blur, while the capsule shape, which is the view's
// own property, still comes out right. Spotify's own Reprise glass builds its effect the same way.
static NSInteger glassStyle;
static UIColor *glassTint;
static BOOL glassInteractive;

void SGGlassSetLook(NSInteger style, UIColor *tint, BOOL interactive) {
    glassStyle = style;
    glassTint = tint;
    glassInteractive = interactive;
}

UIVisualEffect *SGGlassEffect(void) {
    Class glass = NSClassFromString(@"UIGlassEffect");
    if ([glass respondsToSelector:@selector(effectWithStyle:)]) {
        UIVisualEffect *effect = [glass effectWithStyle:glassStyle];
        if (glassTint) [effect setValue:glassTint forKey:@"tintColor"];
        if (glassInteractive) [effect setValue:@YES forKey:@"interactive"];
        return effect;
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
}

// Read once: the switch, like every switch, takes effect at the next launch. The redesign's only: the native look
// never draws legacy glass.
BOOL SGUseLegacyGlass(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        on = SGLegacyGlassAvailable() && SGRedesignedUI() && SGFlag(SGKeyLegacyGlass, NO);
    });
    return on;
}

static UIView *newPane(void) {
    UIView *glass;
    if (SGUseLegacyGlass()) {
        glass = [[SGLegacyGlassView alloc] initWithFrame:CGRectZero];
    } else {
        glass = [[UIVisualEffectView alloc] initWithEffect:SGGlassEffect()];
    }
    glass.userInteractionEnabled = NO;
    // A pane goes in at index 0, but a host that rebuilds its content puts that in at index 0 too
    // and the pane would end up over it. Depth keeps a pane behind whatever the host draws.
    glass.layer.zPosition = -1;
    return glass;
}

UIView *SGGlassFor(UIView *host, const void *key) {
    UIView *glass = objc_getAssociatedObject(host, key);
    if (!glass) {
        glass = newPane();
        objc_setAssociatedObject(host, key, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != host) [host insertSubview:glass atIndex:0];
    return glass;
}

static char kPanesKey;

UIView *SGGlassAt(UIView *host, NSUInteger index) {
    NSMutableArray<UIView *> *panes = objc_getAssociatedObject(host, &kPanesKey);
    if (!panes) {
        panes = [NSMutableArray array];
        objc_setAssociatedObject(host, &kPanesKey, panes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    while (panes.count <= index) [panes addObject:newPane()];
    UIView *glass = panes[index];
    glass.hidden = NO;
    if (glass.superview != host) [host insertSubview:glass atIndex:0];
    return glass;
}

void SGHideGlassFrom(UIView *host, NSUInteger count) {
    NSArray<UIView *> *panes = objc_getAssociatedObject(host, &kPanesKey);
    for (NSUInteger i = count; i < panes.count; i++) panes[i].hidden = YES;
}

void SGShapeGlass(UIView *glass, CGFloat radius, BOOL capsule) {
    if ([glass isKindOfClass:SGLegacyGlassView.class]) {
        SGLegacyGlassView *legacy = (SGLegacyGlassView *)glass;
        legacy.cornerRadius = radius;
        legacy.capsule = capsule;
        return;
    }
    // The classes and what they answer to are fixed once loaded; whether this pane takes a configuration is asked each time.
    static Class config, cornerRadius;
    static BOOL capsules, uniform;
    static id cachedCapsule;
    static NSCache<NSNumber *, id> *uniformShapes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        config = NSClassFromString(@"UICornerConfiguration");
        cornerRadius = NSClassFromString(@"UICornerRadius");
        capsules = [config respondsToSelector:@selector(capsuleConfiguration)];
        uniform = [config respondsToSelector:@selector(configurationWithUniformRadius:)] && [cornerRadius respondsToSelector:@selector(fixedRadius:)];
        if (capsules) cachedCapsule = [config capsuleConfiguration];
        if (uniform) {
            uniformShapes = [NSCache new];
            uniformShapes.countLimit = 32;
        }
    });
    id shape = nil;
    if (config && [glass respondsToSelector:@selector(setCornerConfiguration:)]) {
        if (capsule && capsules) {
            shape = cachedCapsule;
        } else if (uniform) {
            NSNumber *radiusKey = @(radius);
            shape = [uniformShapes objectForKey:radiusKey];
            if (!shape) {
                shape = [config configurationWithUniformRadius:[cornerRadius fixedRadius:radius]];
                if (shape) [uniformShapes setObject:shape forKey:radiusKey];
            }
        }
    }
    if (shape) {
        BOOL same = [glass respondsToSelector:@selector(cornerConfiguration)] &&
                    [((id (*)(id, SEL))objc_msgSend)(glass, @selector(cornerConfiguration)) isEqual:shape];
        if (!same) [glass setCornerConfiguration:shape];
        if (glass.clipsToBounds) glass.clipsToBounds = NO;
    } else {
        CGFloat wantRadius = capsule ? glass.bounds.size.height / 2 : radius;
        if (glass.layer.cornerRadius != wantRadius) glass.layer.cornerRadius = wantRadius;
        if (glass.layer.cornerCurve != kCACornerCurveContinuous) glass.layer.cornerCurve = kCACornerCurveContinuous;
        if (!glass.clipsToBounds) glass.clipsToBounds = YES;
    }
}

void SGPresentDark(UIViewController *controller) {
    controller.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    controller.presentationController.overrideTraitCollection = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
}
