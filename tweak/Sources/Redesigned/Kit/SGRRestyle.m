#import <objc/message.h>
#import <CoreText/SFNTLayoutTypes.h>
#import "Core/SGCore.h"
#import "Shared/Navigation/TabItems.h"
#import "SGRRestyle.h"
#import "SGRTokens.h"

static char kPlateKey, kImageObserverKey, kLayoutObserverKey, kSuppressedKey;
static char kTemporaryAlphaGuardKey, kHitTestFilterKey;

#pragma mark - instance subclasses

// A Swift class can lose its metadata when the runtime makes a subclass of it, and an instance KVO
// already swapped the class of would be swapped back when its last observer goes; neither is subclassed.
static BOOL subclassable(Class cls) {
    const char *name = class_getName(cls);
    return strncmp(name, "_Tt", 3) != 0 && !strchr(name, '.') && strncmp(name, "NSKVONotifying_", 15) != 0;
}

// The class `prefix` + the instance's class, made once, answering `class` with the original so
// isKindOfClass:, NSStringFromClass and the tree dumps see what Spotify made.
static Class instanceSubclass(Class original, const char *prefix, void (^install)(Class subclass, Class original)) {
    NSString *name = [NSString stringWithFormat:@"%s%s", prefix, class_getName(original)];
    Class subclass = objc_getClass(name.UTF8String);
    if (subclass) return subclass;
    subclass = objc_allocateClassPair(original, name.UTF8String, 0);
    if (!subclass) return Nil;
    install(subclass, original);
    class_addMethod(subclass, @selector(class), imp_implementationWithBlock(^Class(id self) { return original; }), "#@:");
    objc_registerClassPair(subclass);
    return subclass;
}

// Moves the view into the subclass unless it is already in it; NO when the view cannot be subclassed.
static BOOL adopt(UIView *view, const char *prefix, void (^install)(Class subclass, Class original)) {
    Class current = object_getClass(view);
    if (strncmp(class_getName(current), prefix, strlen(prefix)) == 0) return YES;
    if (!subclassable(current)) return NO;
    Class subclass = instanceSubclass(current, prefix, install);
    if (!subclass) return NO;
    object_setClass(view, subclass);
    return YES;
}

static void addOverride(Class subclass, Class original, SEL selector, id block) {
    Method method = class_getInstanceMethod(original, selector);
    if (method) class_addMethod(subclass, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

#pragma mark - the class itself

// What an instance of one of Spotify's own classes cannot have -- a subclass of its own -- the class every
// instance of it shares can: the override goes on the class, the way each of the tweak's %hooks does. The
// class is taken off the instance rather than named, since Encore's names carry a build hash that moves with
// every Spotify release, and it is given the override once; an instance that never asked to be watched pays
// one associated-object lookup for it.
//
// `make` is handed the implementation the override stands in front of and answers the block that replaces
// it; that block must call the one it was given first. The implementation replaced is the class's own where
// it has one -- so nothing above it in the hierarchy, UIKit's own classes included, is touched -- and the
// inherited one where it does not.
static BOOL overrideOnClass(Class cls, SEL selector, id (^make)(IMP replaced)) {
    if (!cls || !selector) return NO;
    // Never the class KVO made for one instance: it is swapped away again when the last observer goes, and
    // the override with it. Everything else here is a class Spotify itself wrote.
    if (strncmp(class_getName(cls), "NSKVONotifying_", 15) == 0) return NO;
    // Done already? A class is an object too, and a selector is a pointer unique to its name, so the class
    // carries its own mark per selector -- a plain lookup, since callers ask again on every pass they make.
    if (objc_getAssociatedObject(cls, (void *)selector)) return YES;

    Method inherited = class_getInstanceMethod(cls, selector);
    if (!inherited) return NO;
    Method own = nil;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) own = methods[i];
    }
    free(methods);
    IMP replaced = own ? method_getImplementation(own)
                       : class_getMethodImplementation(class_getSuperclass(cls), selector);
    if (!replaced) return NO;

    IMP override = imp_implementationWithBlock(make(replaced));
    if (own) method_setImplementation(own, override);
    else if (!class_addMethod(cls, selector, override, method_getTypeEncoding(inherited))) return NO;
    objc_setAssociatedObject(cls, (void *)selector, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

// Said once per class: what could not be watched at all, and what had to be watched through its class.
static void logWatch(UIView *view, SEL selector, BOOL kept, BOOL onClass) {
    if (kept && !onClass) return;
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    NSString *name = NSStringFromClass(object_getClass(view));
    NSString *mark = [NSString stringWithFormat:@"%@ %s", name, sel_getName(selector)];
    if ([logged containsObject:mark]) return;
    [logged addObject:mark];
    if (!kept) SGLog(@"redesign kit: %@ cannot be watched for %s", name, sel_getName(selector));
    else SGLog(@"redesign kit: %@ watched for %s through its class", name, sel_getName(selector));
}

#pragma mark - views

BOOL SGRFilterHitTest(UIView *view, UIView *(^filter)(UIView *hit, CGPoint point)) {
    if (!view) return NO;
    if (filter && !objc_getAssociatedObject(view, &kHitTestFilterKey)) {
        BOOL kept = adopt(view, "SGRHitTest_", ^(Class subclass, Class original) {
            SEL selector = @selector(hitTest:withEvent:);
            IMP replaced = class_getMethodImplementation(original, selector);
            addOverride(subclass, original, selector, ^UIView *(UIView *self, CGPoint point, UIEvent *event) {
                UIView *hit = ((UIView *(*)(id, SEL, CGPoint, UIEvent *))replaced)(self, selector, point, event);
                UIView *(^apply)(UIView *, CGPoint) = objc_getAssociatedObject(self, &kHitTestFilterKey);
                return apply ? apply(hit, point) : hit;
            });
        });
        if (!kept) return NO;
    }
    objc_setAssociatedObject(view, &kHitTestFilterKey, filter, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return YES;
}

// Share the class-level setter with permanent suppression, so the two features
// cannot replace one another's hook on the same Encore class.
static BOOL keepSpotifyAlphaSetter(UIView *view) {
    BOOL spotifys = [[NSBundle bundleForClass:view.class].bundlePath hasPrefix:NSBundle.mainBundle.bundlePath];
    return spotifys && overrideOnClass(view.class, @selector(setAlpha:), ^id(IMP replaced) {
        return ^(UIView *self, CGFloat alpha) {
            BOOL (^guard)(void) = objc_getAssociatedObject(self, &kTemporaryAlphaGuardKey);
            BOOL suppress = objc_getAssociatedObject(self, &kSuppressedKey) != nil || (guard && guard());
            ((void (*)(id, SEL, CGFloat))replaced)(self, @selector(setAlpha:), suppress ? 0 : alpha);
        };
    });
}

BOOL SGRSetTemporaryAlphaGuard(UIView *view, BOOL (^guard)(void)) {
    if (!view) return NO;
    if (!guard) {
        objc_setAssociatedObject(view, &kTemporaryAlphaGuardKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return YES;
    }
    BOOL kept = keepSpotifyAlphaSetter(view);
    if (kept) objc_setAssociatedObject(view, &kTemporaryAlphaGuardKey, guard, OBJC_ASSOCIATION_COPY_NONATOMIC);
    else logWatch(view, @selector(setAlpha:), NO, NO);
    return kept;
}

void SGRSuppress(UIView *view) {
    if (!view) return;
    BOOL kept = adopt(view, "SGRSuppressed_", ^(Class subclass, Class original) {
        addOverride(subclass, original, @selector(setAlpha:), ^(UIView *self, CGFloat alpha) {
            struct objc_super parent = {self, original};
            ((void (*)(struct objc_super *, SEL, CGFloat))objc_msgSendSuper)(&parent, @selector(setAlpha:), 0);
        });
        addOverride(subclass, original, @selector(setUserInteractionEnabled:), ^(UIView *self, BOOL enabled) {
            struct objc_super parent = {self, original};
            ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&parent, @selector(setUserInteractionEnabled:), NO);
        });
    });
    // One of Spotify's Swift classes (an Encore button, whose state render sets its alpha back to 1) keeps it
    // through an override on the class, which only holds the instances marked here. The class `class` answers,
    // so an instance KVO observes (the player's repeat button) is held too: KVO's class passes setAlpha: on to it.
    // Only a class inside the app: a plain UILabel KVO observes answers UILabel, which must never be touched.
    // An instance marked on an earlier call is held already: callers ask on every layout pass.
    BOOL onClass = objc_getAssociatedObject(view, &kSuppressedKey) != nil;
    if (!kept && !onClass) {
        onClass = keepSpotifyAlphaSetter(view);
        if (onClass) objc_setAssociatedObject(view, &kSuppressedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        logWatch(view, @selector(setAlpha:), onClass, onClass);
    }
    view.alpha = 0;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static BOOL hasMonospacedDigits(UIFont *font) {
    for (NSDictionary *setting in font.fontDescriptor.fontAttributes[UIFontDescriptorFeatureSettingsAttribute]) {
        if ([setting[UIFontFeatureTypeIdentifierKey] integerValue] == kNumberSpacingType
            && [setting[UIFontFeatureSelectorIdentifierKey] integerValue] == kMonospacedNumbersSelector) return YES;
    }
    return NO;
}

static void applyMonospaced(UILabel *label, Class original) {
    NSAttributedString *text = label.attributedText;
    struct objc_super parent = {label, original};
    if (!text.length) {
        UIFont *font = label.font;
        if (font && !hasMonospacedDigits(font)) {
            ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&parent, @selector(setFont:), SGRMonospacedDigitsFont(font));
        }
        return;
    }
    __block NSMutableAttributedString *mapped = nil;
    [text enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(UIFont *font, NSRange range, BOOL *stop) {
        if (!font || hasMonospacedDigits(font)) return;
        if (!mapped) mapped = [text mutableCopy];
        [mapped addAttribute:NSFontAttributeName value:SGRMonospacedDigitsFont(font) range:range];
    }];
    if (mapped) ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&parent, @selector(setAttributedText:), mapped);
}

// Spotify's setters run first; what they left is then given the feature through the original class's
// own setters. UILabel may set one property through another, so a pass started inside a pass is
// skipped rather than trusted to settle.
static BOOL sg_keepingMonospaced = NO;

static void keepMonospaced(UILabel *label, Class original) {
    if (sg_keepingMonospaced) return;
    sg_keepingMonospaced = YES;
    applyMonospaced(label, original);
    sg_keepingMonospaced = NO;
}

void SGRMonospacedDigits(UILabel *label) {
    if (![label isKindOfClass:UILabel.class]) return;
    BOOL kept = adopt(label, "SGRMonospaced_", ^(Class subclass, Class original) {
        for (NSString *name in @[@"setText:", @"setAttributedText:", @"setFont:"]) {
            SEL selector = NSSelectorFromString(name);
            addOverride(subclass, original, selector, ^(UILabel *self, id value) {
                struct objc_super parent = {self, original};
                ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&parent, selector, value);
                keepMonospaced(self, original);
            });
        }
    });
    Class original = kept ? class_getSuperclass(object_getClass(label)) : object_getClass(label);
    keepMonospaced(label, original);
}

// Only the views that asked: everything else of the class carrying the override goes straight back out.
static void reportImage(UIImageView *view) {
    NSDictionary<NSValue *, void (^)(UIImageView *)> *blocks = objc_getAssociatedObject(view, &kImageObserverKey);
    for (void (^block)(UIImageView *) in blocks.allValues) block(view);
}

BOOL SGRObserveImage(UIImageView *view, const void *key, void (^changed)(UIImageView *view)) {
    if (![view isKindOfClass:UIImageView.class]) return NO;
    NSMutableDictionary<NSValue *, void (^)(UIImageView *)> *blocks = objc_getAssociatedObject(view, &kImageObserverKey);
    BOOL first = blocks == nil;
    if (first) {
        blocks = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(view, &kImageObserverKey, blocks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    blocks[[NSValue valueWithPointer:key]] = changed;
    BOOL kept = adopt(view, "SGRImageObserved_", ^(Class subclass, Class original) {
        addOverride(subclass, original, @selector(setImage:), ^(UIImageView *self, UIImage *image) {
            struct objc_super parent = {self, original};
            ((void (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&parent, @selector(setImage:), image);
            reportImage(self);
        });
    });
    // Encore's image views, which is what every picture Spotify loads arrives in, are Swift classes: no
    // instance of one can be given a subclass of its own, so the class itself carries the override.
    BOOL onClass = !kept && overrideOnClass(object_getClass(view), @selector(setImage:), ^id(IMP replaced) {
        return ^(UIImageView *self, UIImage *image) {
            ((void (*)(id, SEL, id))replaced)(self, @selector(setImage:), image);
            reportImage(self);
        };
    });
    if (first) logWatch(view, @selector(setImage:), kept || onClass, onClass);
    return kept || onClass;
}

// A pass the block itself sets off (a frame it moves) reaches layoutSubviews again before the block has
// returned; one level is enough to settle, and re-entering would not end.
static BOOL sg_reportingLayout = NO;

static void reportLayout(UIView *view) {
    if (sg_reportingLayout) return;
    void (^block)(UIView *) = objc_getAssociatedObject(view, &kLayoutObserverKey);
    if (!block) return;
    sg_reportingLayout = YES;
    block(view);
    sg_reportingLayout = NO;
}

BOOL SGRObservesLayout(UIView *view) {
    return view && objc_getAssociatedObject(view, &kLayoutObserverKey) != nil;
}

BOOL SGRObserveLayout(UIView *view, void (^laidOut)(UIView *view)) {
    if (![view isKindOfClass:UIView.class]) return NO;
    objc_setAssociatedObject(view, &kLayoutObserverKey, laidOut, OBJC_ASSOCIATION_COPY_NONATOMIC);
    BOOL kept = adopt(view, "SGRLayoutObserved_", ^(Class subclass, Class original) {
        addOverride(subclass, original, @selector(layoutSubviews), ^(UIView *self) {
            struct objc_super parent = {self, original};
            ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&parent, @selector(layoutSubviews));
            reportLayout(self);
        });
    });
    // One of Spotify's Swift classes (a library filter chip) cannot be subclassed, so the class carries the
    // override, which only ever reports the instances that asked, as SGRObserveImage does. Below iOS 26 only: on 26 the
    // watchers that asked for such a view stay unreported, as they were.
    BOOL onClass = !kept && SGBelowiOS26() && overrideOnClass(object_getClass(view), @selector(layoutSubviews), ^id(IMP replaced) {
        return ^(UIView *self) {
            ((void (*)(id, SEL))replaced)(self, @selector(layoutSubviews));
            reportLayout(self);
        };
    });
    logWatch(view, @selector(layoutSubviews), kept || onClass, onClass);
    return kept || onClass;
}

// An identifier ending in * matches by prefix, for Spotify's ids that carry an entity after a dash.
// The prefix of a wanted id ending in *, nil for one matched whole: worked out once per lookup, not per view.
static NSString *prefixOf(NSString *wanted) {
    return [wanted hasSuffix:@"*"] ? [wanted substringToIndex:wanted.length - 1] : nil;
}

static BOOL identifierMatches(NSString *identifier, NSString *wanted, NSString *prefix) {
    return prefix ? [identifier hasPrefix:prefix] : [identifier isEqualToString:wanted];
}

static UIView *findIdentifier(UIView *view, NSString *identifier, NSString *prefix) {
    if (identifierMatches(view.accessibilityIdentifier, identifier, prefix)) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = findIdentifier(sub, identifier, prefix);
        if (found) return found;
    }
    return nil;
}

BOOL SGRIsAvatar(UIView *view) {
    static Class faceClass;
    if (!faceClass) faceClass = NSClassFromString(@"_TtC29ListeningActivity_ElementsKit21AdaptiveFaceContainer");
    return [view.accessibilityIdentifier isEqualToString:@"Components.UI.SideDrawerButton"]
        || (faceClass && [view isKindOfClass:faceClass]);
}

UIView *SGRFindByIdentifier(UIView *root, NSString *identifier, const void *cacheKey) {
    if (!root || !identifier.length) return nil;
    NSString *prefix = prefixOf(identifier);
    if (!cacheKey) return findIdentifier(root, identifier, prefix);
    return SGFindRemembered(root, cacheKey, ^BOOL(UIView *v) { return identifierMatches(v.accessibilityIdentifier, identifier, prefix); });
}

UIView *SGRChildNamed(UIView *host, NSString *name) {
    for (UIView *sub in host.subviews) {
        if (SGClassIs(sub.class, name)) return sub;
    }
    return nil;
}

UINavigationController *SGRNavigationOf(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:UINavigationController.class]) return (UINavigationController *)r;
    }
    return nil;
}

Class SGRSwiftClass(NSString *module, NSString *name) {
    NSString *mangled = [NSString stringWithFormat:@"_TtC%lu%@%lu%@", (unsigned long)module.length, module, (unsigned long)name.length, name];
    // Once: for a class that is not there the Swift runtime goes through every type of the app, 2 to 3 ms.
    return NSClassFromString(mangled);
}

Class SGRPrivateSwiftClass(NSString *module, NSString *suffix) {
    // The app's own images walked by name, without realizing any class (objc_copyClassList realizes every class of the
    // process, which a launch pays for), each name compared as it is read and none kept.
    const char *prefix = [NSString stringWithFormat:@"_TtC%lu%@", (unsigned long)module.length, module].UTF8String;
    const char *end = suffix.UTF8String;
    const char *bundle = NSBundle.mainBundle.bundlePath.fileSystemRepresentation;
    if (!prefix || !end || !bundle) return nil;
    size_t prefixLength = strlen(prefix), endLength = strlen(end), bundleLength = strlen(bundle);
    Class found = nil;
    unsigned int imageCount = 0;
    const char **images = objc_copyImageNames(&imageCount);
    for (unsigned int i = 0; i < imageCount && !found; i++) {
        if (strncmp(images[i], bundle, bundleLength) != 0) continue;
        unsigned int count = 0;
        const char **classes = objc_copyClassNamesForImage(images[i], &count);
        for (unsigned int j = 0; j < count; j++) {
            const char *name = classes[j];
            size_t length = strlen(name);
            if (length < prefixLength + endLength || strncmp(name, prefix, prefixLength) != 0) continue;
            if (strcmp(name + length - endLength, end) != 0) continue;
            found = objc_getClass(name);
            break;
        }
        free(classes);
    }
    free(images);
    return found;
}

void SGRConceal(UIView *view) {
    if (!view) return;
    if (!view.layer.hidden) view.layer.hidden = YES;
    if (!view.layer.mask) view.layer.mask = [CALayer layer];
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

void SGRReveal(UIView *view) {
    view.layer.hidden = NO;
    view.layer.mask = nil;
    view.userInteractionEnabled = YES;
    view.accessibilityElementsHidden = NO;
}

void SGRFindByIdentifiers(UIView *root, NSArray<NSString *> *identifiers, const void *const cacheKeys[], UIView *__strong found[]) {
    NSMutableArray *prefixes = [NSMutableArray arrayWithCapacity:identifiers.count];
    for (NSString *identifier in identifiers) [prefixes addObject:prefixOf(identifier) ?: NSNull.null];
    SGFindRememberedAll(root, identifiers.count, cacheKeys, ^BOOL(NSUInteger i, UIView *v) {
        NSString *prefix = prefixes[i];
        return identifierMatches(v.accessibilityIdentifier, identifiers[i], prefix == (id)NSNull.null ? nil : prefix);
    }, found);
}

@implementation SGRShadowPlate {
    CGRect _pathBounds;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    _cornerRadius = SGRRadiusArtwork;
    _pathBounds = CGRectNull;
    CALayer *layer = self.layer;
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOpacity = 0.45;
    layer.shadowRadius = 32;
    layer.shadowOffset = CGSizeMake(0, 12);
    return self;
}

- (void)setCornerRadius:(CGFloat)radius {
    _cornerRadius = radius;
    _pathBounds = CGRectNull;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (CGRectEqualToRect(bounds, _pathBounds)) return;
    _pathBounds = bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:_cornerRadius].CGPath;
    [CATransaction commit];
}

@end

SGRShadowPlate *SGRShadowPlateIn(UIView *host, const void *key) {
    if (!host) return nil;
    const void *slot = key ?: &kPlateKey;
    SGRShadowPlate *plate = objc_getAssociatedObject(host, slot);
    if (!plate) {
        plate = [[SGRShadowPlate alloc] initWithFrame:host.bounds];
        objc_setAssociatedObject(host, slot, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (plate.superview != host) [host insertSubview:plate atIndex:0];
    return plate;
}

#pragma mark - Spotify's controls and pages

// Nearly as wide as the cell. The bands are the width of the page -- a row's surface, a carousel's
// collection, a "see more" fade (artist, trees/continuous/3.txt 2026-09-18; episode page and the
// playlist's Recommended songs, trees/continuous/1.txt and 2.txt 2026-09-20) -- while a badge's black
// disc is 26pt and an avatar's ring the same.
static const CGFloat kPaintedShare = 0.75;

// The layer's color, not the view's. -[UIView backgroundColor] answers only what was set through the
// view; a view painted straight on its layer reads back nil there, and the first pass of this left the
// playlist's Refresh band black while everything beside it cleared (device, trees/continuous/1.txt
// 2026-09-20). The layer is where the paint really is, and where the Kit's repaint hook watches for it.
//
// A cell nested inside the cell is walked into only while it is as wide as the band being looked for:
// a card in a carousel is its own and narrower, while the element framework wraps a cell's content in
// views of its own that are the full width, and stopping at one of those is stopping before the paint.
// A "see more" fade lies over the section's last row with the footer drawn on top of both, its button over the
// row's bottom line (Popular's 6th track, device 2026-10-07: the fade over the whole cell, the footer from 40pt).
// With the fade gone, the row fades itself out above the footer instead, so the field shows through, not a paint.
// Only above a section footer (ListSectionFooterElement): the About card lays its photo, a fade and its words out the
// same way, and its photo is not to fade (device 2026-10-08).
static char kRowFadeKey;
static BOOL isFooter(UIView *view) {
    return SGClassNamed(view.class, @"ListSectionFooter");
}

static void fadeRowsAbove(UIView *gradient) {
    NSArray<UIView *> *siblings = gradient.superview.subviews;
    NSUInteger at = [siblings indexOfObject:gradient];
    if (at == NSNotFound || at + 1 >= siblings.count || !isFooter(siblings[at + 1])) return;
    CGFloat footerTop = siblings[at + 1].frame.origin.y;
    for (NSUInteger i = 0; i < at; i++) {
        UIView *row = siblings[i];
        CGFloat top = footerTop - 12 - row.frame.origin.y, bottom = footerTop + 8 - row.frame.origin.y, height = row.bounds.size.height;
        if (footerTop <= row.frame.origin.y || top >= height || height <= 0) continue;
        CAGradientLayer *fade = objc_getAssociatedObject(row, &kRowFadeKey);
        if (!fade) {
            fade = [CAGradientLayer layer];
            fade.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
            objc_setAssociatedObject(row, &kRowFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        fade.frame = row.bounds;
        fade.locations = @[@(fmax(0, top) / height), @(fmin(bottom, height) / height)];
        [CATransaction commit];
        if (row.layer.mask != fade) row.layer.mask = fade;
    }
}

// A row reused away from the footer, with no fade and footer after it any more, is shown whole again.
static BOOL aboveFooter(UIView *row) {
    NSArray<UIView *> *siblings = row.superview.subviews;
    NSUInteger at = [siblings indexOfObject:row];
    for (NSUInteger i = at + 1; at != NSNotFound && i + 1 < siblings.count; i++) {
        if (SGClassNamed(siblings[i].class, @"GradientView") && isFooter(siblings[i + 1])) return YES;
    }
    return NO;
}

static void clearPaint(UIView *view, UIView *cell, CGFloat wide) {
    BOOL full = view.bounds.size.width >= wide;
    if (view != cell && !full && [view isKindOfClass:UICollectionViewCell.class]) return;
    // A row's fade is only ever in place as its mask, so an unmasked view has none to take off.
    CALayer *mask = view.layer.mask;
    if (mask && mask == objc_getAssociatedObject(view, &kRowFadeKey) && !aboveFooter(view)) view.layer.mask = nil;
    if (full) {
        // Read off the layer, written through the view, so the two are left saying the same thing: the
        // clear color lands on both, and reads back with an alpha the next pass does not take for paint.
        CGColorRef color = view.layer.backgroundColor;
        if (color && SGIsBaseSurface(color)) view.backgroundColor = UIColor.clearColor;
        if (SGClassNamed(view.class, @"GradientView")) {
            if (!view.layer.mask) view.layer.mask = [CALayer layer];
            fadeRowsAbove(view);
        }
    }
    // What is narrower holds no paint as wide as the cell. One with no width has not been laid out yet.
    if (view != cell && !full && view.bounds.size.width > 0) return;
    for (UIView *sub in view.subviews) clearPaint(sub, cell, wide);
}

void SGRClearCellPaint(UIView *cell) {
    if (!cell) return;
    clearPaint(cell, cell, cell.bounds.size.width * kPaintedShare);
}

static char kHeldKey;   // the frame a cell's content was put at

BOOL SGRHoldContent(UICollectionViewCell *cell, CGRect frame) {
    UIView *content = cell.contentView;
    if (content.autoresizingMask & UIViewAutoresizingFlexibleHeight) content.autoresizingMask &= ~UIViewAutoresizingFlexibleHeight;
    BOOL moves = !CGRectEqualToRect(content.frame, frame);
    if (moves) content.frame = frame;
    if (!SGRContentHeld(cell)) objc_setAssociatedObject(cell, &kHeldKey, [NSValue valueWithCGRect:content.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return moves;
}

BOOL SGRContentHeld(UICollectionViewCell *cell) {
    NSValue *held = objc_getAssociatedObject(cell, &kHeldKey);
    return held && CGRectEqualToRect(cell.contentView.frame, held.CGRectValue);
}

void SGRReleaseContent(UICollectionViewCell *cell) {
    objc_setAssociatedObject(cell, &kHeldKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    cell.contentView.autoresizingMask |= UIViewAutoresizingFlexibleHeight;
    cell.contentView.frame = cell.bounds;
}

BOOL SGRRightToLeft(UIView *view) {
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

// The row pins its one content view to its edges with four constraints of its own (9.1.90 and 9.2.10, read off a row in
// the simulator).
static char kEdgesKey;
static const CGFloat kSpotifyRowPadding = 8;

UIView *SGRListRowIn(UIView *cell) {
    static char kListRowKey;
    return SGFindRemembered(cell, &kListRowKey, ^BOOL(UIView *v) { return SGClassEndsWith(v.class, @"Encore7ListRow"); });
}

BOOL SGRRowPadded(UIView *row) {
    return objc_getAssociatedObject(row, &kEdgesKey) != nil;
}

BOOL SGRSetRowPadding(UIView *row, CGFloat padding) {
    if (UIContentSizeCategoryIsAccessibilityCategory(row.traitCollection.preferredContentSizeCategory)) padding = kSpotifyRowPadding;
    NSArray<NSLayoutConstraint *> *edges = objc_getAssociatedObject(row, &kEdgesKey);
    if (edges.count != 2 || !edges[0].active || !edges[1].active) {
        edges = [row.constraints filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSLayoutConstraint *c, NSDictionary *bindings) {
            return c.firstAttribute == c.secondAttribute && c.relation == NSLayoutRelationEqual && c.constant != 0 && (c.firstItem == row || c.secondItem == row)
                && (c.firstAttribute == NSLayoutAttributeTop || c.firstAttribute == NSLayoutAttributeBottom);
        }]];
        if (edges.count != 2) return NO;
        objc_setAssociatedObject(row, &kEdgesKey, edges, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row invalidateIntrinsicContentSize];
    }
    BOOL changed = NO;
    for (NSLayoutConstraint *edge in edges) {
        CGFloat constant = copysign(padding, edge.constant);
        if (edge.constant == constant) continue;
        edge.constant = constant;
        changed = YES;
    }
    return changed;
}

// The way a tap on Spotify's own button would fire it: the first control under it, through the actions
// it registered, and through accessibility for an Encore control that reads its touches from a gesture
// recognizer instead -- which is every one of Spotify's own Swift controls. A plain view with a tap on it (the artist's
// AI Persona badge) does not answer accessibility, so its recognizer is fired.
void SGRActivate(UIView *source) {
    if (!source) return;
    UIControl *control = (UIControl *)SGFirstView(source, ^BOOL(UIView *v) {
        return [v isKindOfClass:UIControl.class];
    });
    if (control && SGRFire(control)) return;
    id target = control ?: source;
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    NSString *name = NSStringFromClass([target class]);
    if (![logged containsObject:name]) {
        [logged addObject:name];
        SGLog(@"redesign kit: %@ fired through accessibility", name);
    }
    // Only a plain view, which does nothing when activated: a control that acted and answered NO would act twice.
    if (![target accessibilityActivate] && [target class] == UIView.class) fireTapRecognizers(target);
}

BOOL SGRFire(UIControl *control) {
    if (![control isKindOfClass:UIControl.class]) return NO;
    __block UIControlEvents registered = control.allControlEvents;
    [control enumerateEventHandlers:^(UIAction *action, id target, SEL selector, UIControlEvents events, BOOL *stop) {
        registered |= events;
    }];
    UIControlEvents fire = (registered & UIControlEventPrimaryActionTriggered) ? UIControlEventPrimaryActionTriggered
                         : (registered & UIControlEventTouchUpInside) ? UIControlEventTouchUpInside : 0;
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    NSString *name = NSStringFromClass(control.class);
    if (![logged containsObject:name]) {
        [logged addObject:name];
        SGLog(@"redesign kit: %@ fires %@ (events 0x%lx)", name, fire == UIControlEventPrimaryActionTriggered ? @"its primary action" : fire ? @"touch up inside" : @"nothing", (unsigned long)registered);
    }
    if (!fire) return NO;
    [control sendActionsForControlEvents:fire];
    return YES;
}

static char kWatchedLayoutKey, kOwnFrameKey, kRoomKey;

BOOL SGRWatchLayout(UIView *view, void (^laidOut)(UIView *view)) {
    if (!view || objc_getAssociatedObject(view, &kWatchedLayoutKey)) return view != nil;
    if (!SGRObserveLayout(view, laidOut)) return NO;
    objc_setAssociatedObject(view, &kWatchedLayoutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

SGRListRoom SGRListRoomOf(UIView *view) {
    CGRect frame = view.frame;
    NSValue *own = objc_getAssociatedObject(view, &kOwnFrameKey);
    NSValue *room = objc_getAssociatedObject(view, &kRoomKey);
    if (!room || !own || !CGRectEqualToRect(own.CGRectValue, frame)) {
        CGFloat height = view.superview.bounds.size.height;
        SGRListRoom read = {MAX(frame.origin.y, 0), MAX(height - CGRectGetMaxY(frame), 0)};
        room = [NSValue valueWithBytes:&read objCType:@encode(SGRListRoom)];
        objc_setAssociatedObject(view, &kRoomKey, room, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRListRoom result;
    [room getValue:&result];
    return result;
}

void SGRSetOwnFrame(UIView *view, CGRect frame) {
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    objc_setAssociatedObject(view, &kOwnFrameKey, [NSValue valueWithCGRect:view.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void SGRSetListInsets(UIScrollView *list, UIEdgeInsets inset) {
    if (list.contentInsetAdjustmentBehavior != UIScrollViewContentInsetAdjustmentNever) list.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    UIEdgeInsets old = list.contentInset;
    BOOL moving = list.isDragging || list.isDecelerating;
    if (fabs(old.bottom - inset.bottom) < 0.5 && fabs(old.top - inset.top) < 0.5) {
        if (!moving && inset.top > 0 && fabs(list.contentOffset.y) < 0.5) list.contentOffset = CGPointMake(0, -inset.top);
        return;
    }
    BOOL atTop = list.contentOffset.y <= -old.top + 1;
    list.contentInset = inset;
    list.verticalScrollIndicatorInsets = inset;
    if (atTop && !moving) list.contentOffset = CGPointMake(0, -inset.top);
}

void SGRRunListToFoot(UIScrollView *list, UIView *page, CGFloat top, BOOL fromTop) {
    UIView *host = list.superview;
    CGFloat height = host.bounds.size.height;
    if (!host || height < 1) return;
    SGRListRoom room = SGRListRoomOf(list);
    CGFloat y = fromTop ? 0 : list.frame.origin.y;
    SGRSetOwnFrame(list, CGRectMake(list.frame.origin.x, y, list.frame.size.width, height - y));
    SGRSetListInsets(list, UIEdgeInsetsMake(top + (fromTop ? room.top : 0), 0, MAX(room.below, page.safeAreaInsets.bottom), 0));
}

UICollectionView *SGRPageListIn(UIView *view, const void *key) {
    CGFloat wide = view.bounds.size.width * 0.9;
    return (UICollectionView *)SGFindRemembered(view, key, ^BOOL(UIView *v) {
        return [v isKindOfClass:UICollectionView.class] && v.bounds.size.width >= wide;
    });
}

BOOL SGRSendSearchAction(UIControl *control) {
    for (NSNumber *event in @[@(UIControlEventTouchUpInside), @(UIControlEventPrimaryActionTriggered)]) {
        if (control.allControlEvents & event.unsignedIntegerValue) {
            [control sendActionsForControlEvents:event.unsignedIntegerValue];
            return YES;
        }
    }
    return NO;
}
