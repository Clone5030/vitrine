#import "SGViewTree.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>

void SGForEachView(UIView *view, void (^fn)(UIView *)) {
    fn(view);
    for (UIView *sub in view.subviews) SGForEachView(sub, fn);
}

UIView *SGLazyChild(UIView *host, const void *key, UIView *(^make)(void)) {
    UIView *v = objc_getAssociatedObject(host, key);
    if (!v) {
        v = make();
        objc_setAssociatedObject(host, key, v, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return v;
}

CGRect SGFrameIn(UIView *view, UIView *target) {
    return [view.superview convertRect:view.frame toView:target];
}

BOOL SGIsInside(UIView *view, UIView *root) {
    if (!root) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIVisualEffectView.class]) return NO;
        if (v == root) return YES;
    }
    return NO;
}

BOOL SGShownUnder(UIView *view, UIView *root) {
    for (UIView *v = view; v && v != root; v = v.superview) {
        if (v.hidden) return NO;
    }
    return YES;
}

BOOL SGIsRow(UIView *view) {
    return [view isKindOfClass:UIStackView.class] && view.bounds.size.width > 200 && ((UIStackView *)view).arrangedSubviews.count >= 2;
}

UIView *SGFirstView(UIView *view, BOOL (^match)(UIView *view)) {
    if (match(view)) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = SGFirstView(sub, match);
        if (found) return found;
    }
    return nil;
}

UIStackView *SGRowIn(UIView *host) {
    return (UIStackView *)SGFirstView(host, ^BOOL(UIView *v) { return SGIsRow(v); });
}

typedef NS_ENUM(NSInteger, SGNameTest) { SGNameContains, SGNameEndsWith, SGNameIs, SGNameStartsWith };

// One answer per class and marker, kept in `cache`. Markers are literals, so the outer level goes by the pointer and
// never hashes the string. The lock lets a layer's paint hook ask off the main thread.
static BOOL classAnswer(NSMapTable<NSString *, NSMutableDictionary *> *__strong *cache, Class cls, NSString *marker, SGNameTest test) {
    if (!cls || !marker) return NO;
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    // One section: a miss works out its answer under the lock, once per class and marker, and calls nothing that
    // takes it again.
    os_unfair_lock_lock(&lock);
    if (!*cache) *cache = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                                                valueOptions:NSPointerFunctionsStrongMemory];
    NSMutableDictionary *answers = [*cache objectForKey:marker];
    if (!answers) [*cache setObject:(answers = [NSMutableDictionary dictionary]) forKey:marker];
    NSNumber *answer = answers[(id<NSCopying>)cls];
    if (!answer) {
        NSString *name = NSStringFromClass(cls);
        answers[(id<NSCopying>)cls] = answer = @(test == SGNameContains ? [name containsString:marker]
                                                 : test == SGNameEndsWith ? [name hasSuffix:marker]
                                                 : test == SGNameIs ? [name isEqualToString:marker]
                                                 : [name hasPrefix:marker]);
    }
    os_unfair_lock_unlock(&lock);
    return answer.boolValue;
}

BOOL SGClassNamed(Class cls, NSString *marker) {
    static NSMapTable *cache;
    return classAnswer(&cache, cls, marker, SGNameContains);
}

BOOL SGClassEndsWith(Class cls, NSString *suffix) {
    static NSMapTable *cache;
    return classAnswer(&cache, cls, suffix, SGNameEndsWith);
}

BOOL SGClassIs(Class cls, NSString *name) {
    static NSMapTable *cache;
    return classAnswer(&cache, cls, name, SGNameIs);
}

BOOL SGClassStartsWith(Class cls, NSString *prefix) {
    static NSMapTable *cache;
    return classAnswer(&cache, cls, prefix, SGNameStartsWith);
}

BOOL SGHasClass(UIView *root, NSString *marker) {
    return SGFirstView(root, ^BOOL(UIView *v) { return SGClassNamed(v.class, marker); }) != nil;
}

@interface SGWeakBox : NSObject
@property (nonatomic, weak) UIView *value;
@end

@implementation SGWeakBox
@end

static UIView *remembered(UIView *root, const void *key, BOOL (^match)(UIView *view)) {
    SGWeakBox *box = objc_getAssociatedObject(root, key);
    UIView *cached = box.value;
    return cached && match(cached) && [cached isDescendantOfView:root] ? cached : nil;
}

static void remember(UIView *root, const void *key, UIView *found) {
    SGWeakBox *box = objc_getAssociatedObject(root, key);
    if (!box) {
        box = [SGWeakBox new];
        objc_setAssociatedObject(root, key, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.value = found;
}

UIView *SGFindRemembered(UIView *root, const void *key, BOOL (^match)(UIView *view)) {
    if (!root) return nil;
    UIView *found = remembered(root, key, match);
    if (found) return found;
    found = SGFirstView(root, match);
    if (found) remember(root, key, found);
    return found;
}

// Depth first like SGFirstView, testing every key still wanted at each view, so each takes the first view it
// accepts; done once every key has one.
static void matchAll(UIView *view, NSUInteger count, BOOL (^match)(NSUInteger i, UIView *view), UIView *__strong out[], NSUInteger *left) {
    for (NSUInteger i = 0; i < count; i++) {
        if (out[i] || !match(i, view)) continue;
        out[i] = view;
        if (!--*left) return;
    }
    for (UIView *sub in view.subviews) {
        matchAll(sub, count, match, out, left);
        if (!*left) return;
    }
}

void SGFindRememberedAll(UIView *root, NSUInteger count, const void *const keys[], BOOL (^match)(NSUInteger i, UIView *view), UIView *__strong out[]) {
    NSUInteger left = 0;
    for (NSUInteger i = 0; i < count; i++) {
        out[i] = root ? remembered(root, keys[i], ^BOOL(UIView *v) { return match(i, v); }) : nil;
        if (!out[i]) left++;
    }
    if (!root || !left) return;
    matchAll(root, count, match, out, &left);
    for (NSUInteger i = 0; i < count; i++) {
        if (out[i]) remember(root, keys[i], out[i]);
    }
}

UIView *SGFindIdentifier(UIView *root, NSString *prefix, const void *key) {
    return SGFindRemembered(root, key, ^BOOL(UIView *v) { return [v.accessibilityIdentifier hasPrefix:prefix]; });
}

UIView *SGCellContent(UIView *cell) {
    for (UIView *sub in cell.subviews) {
        if (!SGClassEndsWith(sub.class, @"ElevatedContentProxyView")) continue;
        Ivar ivar = class_getInstanceVariable(sub.class, "elevatedView");
        return (ivar ? object_getIvar(sub, ivar) : nil) ?: cell;
    }
    return cell;
}

void SGFindIdentifiers(UIView *root, NSUInteger count, NSString *const prefixes[], const void *const keys[], UIView *__strong out[]) {
    SGFindRememberedAll(root, count, keys, ^BOOL(NSUInteger i, UIView *v) { return [v.accessibilityIdentifier hasPrefix:prefixes[i]]; }, out);
}

BOOL SGKeepsColor(UIView *view) {
    return [view isKindOfClass:UIImageView.class] || [view isKindOfClass:UILabel.class] || view.bounds.size.height <= 4;
}

void SGStripBackgrounds(UIView *view) {
    if ([view isKindOfClass:UIVisualEffectView.class]) return;
    Class cls = view.class;
    // The karaoke views paint nothing to strip and hold a label for every word in sight.
    if (SGClassNamed(cls, @"SGRKaraoke")) return;
    if (!SGKeepsColor(view) && view.layer.backgroundColor) view.layer.backgroundColor = NULL;
    if (!view.hidden && ([view.layer isKindOfClass:CAGradientLayer.class] || SGClassNamed(cls, @"GradientView"))) view.hidden = YES;
    for (CALayer *layer in view.layer.sublayers) {
        if (!layer.hidden && [layer isKindOfClass:CAGradientLayer.class]) layer.hidden = YES;
    }
    for (UIView *sub in view.subviews) SGStripBackgrounds(sub);
}

BOOL SGIsVisibleColor(CGColorRef color) {
    if (!color || CGColorGetAlpha(color) < 0.05) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    CGFloat brightest = 0;
    for (size_t i = 0; i + 1 < n; i++) brightest = MAX(brightest, c[i]);
    return brightest > 0.08;
}

BOOL SGIsLightColor(CGColorRef color) {
    if (!color || CGColorGetAlpha(color) < 0.5) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    for (size_t i = 0; i + 1 < n; i++) if (c[i] < 0.85) return NO;
    return YES;
}

// Lighter grays (#1F1F1F placeholders, #292929 cards) and translucent paint stay.
BOOL SGIsBaseSurface(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetAlpha(color) < 0.95) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    if (n == 2) return c[0] <= 0.10;
    if (n < 3) return NO;
    return c[0] <= 0.10 && fabs(c[0] - c[1]) < 0.02 && fabs(c[1] - c[2]) < 0.02;
}

BOOL SGLooksLikeCard(UIView *view, CGColorRef color) {
    CGSize size = view.bounds.size;
    return size.height >= 40 && size.height <= 140 && size.width >= 200 && SGIsVisibleColor(color);
}

BOOL SGIsFaintWhite(CGColorRef color) {
    if (!color || CGColorGetAlpha(color) > 0.3) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    for (size_t i = 0; i + 1 < n; i++) if (c[i] < 0.9) return NO;
    return n >= 2;
}

// iOS 27.1's reserved regions, called by name: the SDK that builds a release may be older.
CGRect SGFoldIn(UIView *view) {
    SEL regions = NSSelectorFromString(@"reservedRegionsOfKind:options:");
    if (![view respondsToSelector:regions]) return CGRectZero;
    id kind = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"UIViewReservedRegionKind"), NSSelectorFromString(@"divisionRegionKind"));
    const NSUInteger includeInactive = 1;
    for (id region in ((NSArray *(*)(id, SEL, id, NSUInteger))objc_msgSend)(view, regions, kind, includeInactive)) {
        CGRect frame = [[region valueForKey:@"frame"] CGRectValue];
        if (frame.size.height > frame.size.width) return frame;
    }
    return CGRectZero;
}

void SGKeepInFront(UIView *parent, NSArray<UIView *> *views) {
    NSArray<UIView *> *now = parent.subviews;
    if (now.count >= views.count && [[now subarrayWithRange:NSMakeRange(now.count - views.count, views.count)] isEqualToArray:views]) return;
    for (UIView *view in views) [parent bringSubviewToFront:view];
}
