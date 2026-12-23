#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGLegacyGlass.h"
#import "AppLook.h"
#import "LookKit.h"
#import "LookTextures.h"

static UIImage *kept(NSString *key, UIImage *(^draw)(void)) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 60;
    });
    UIImage *image = [cache objectForKey:key];
    if (!image && (image = draw())) [cache setObject:image forKey:key];
    return image;
}

static NSString *sized(NSString *what, CGSize size, CGFloat radius) {
    return [NSString stringWithFormat:@"%@ %.1f %.1f %.1f", what, size.width, size.height, radius];
}

static BOOL empty(CGSize size) { return size.width < 4 || size.height < 4; }

UIImage *SGRLookPlate(CGSize size, CGFloat radius) {
    if (empty(size)) return nil;
    return kept(sized(@"plate", size, radius), ^{ return SGRLookNow().plate(size, radius); });
}

UIImage *SGRLookChosen(CGSize size) {
    if (empty(size)) return nil;
    return kept(sized(@"chosen", size, 0), ^{ return SGRLookNow().chosen(size); });
}

UIImage *SGRLookOverCover(CGSize size, CGFloat radius) {
    UIImage *(^over)(CGSize, CGFloat) = SGRLookNow().overCover;
    if (!over || empty(size)) return nil;
    return kept(sized(@"cover", size, radius), ^{ return over(size, radius); });
}

UIImage *SGRLookGlyph(UIImage *image, BOOL chosen) {
    if (!image) return nil;
    static char kPlainKey, kChosenKey;
    const void *key = chosen ? &kChosenKey : &kPlainKey;
    UIImage *made = objc_getAssociatedObject(image, key);
    if (!made) {
        SGRLook *look = SGRLookNow();
        UIColor *ink = chosen ? look.chosenGlyph : look.barInk;
        made = look.pixels ? SGRTexturePixelGlyph(image, 16, ink) : [image imageWithTintColor:ink renderingMode:UIImageRenderingModeAlwaysOriginal];
        objc_setAssociatedObject(image, key, made, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return made;
}

BOOL SGRLookIsGlass(UIView *view) {
    return [view isKindOfClass:UIVisualEffectView.class] || [view isKindOfClass:SGLegacyGlassView.class];
}

UIView *SGRLookRoom(UIView *view) {
    return SGRLookIsGlass(view) ? ((UIVisualEffectView *)view).contentView : view;
}

void SGRLookCoarsen(UIView *view, CGFloat cell) {
    CALayer *layer = view.layer;
    if (cell <= 0) {
        layer.shouldRasterize = NO;
        return;
    }
    if (!layer || (layer.shouldRasterize && layer.rasterizationScale == 1 / cell)) return;
    layer.rasterizationScale = 1 / cell;
    layer.minificationFilter = kCAFilterTrilinear;
    layer.magnificationFilter = kCAFilterNearest;
    layer.shouldRasterize = YES;
}

UIFont *SGRLookFont(UIFont *font) {
    UIFont *(^type)(UIFont *) = SGRLookNow().type;
    if (!type || !font) return font;
    static NSMutableDictionary<UIFont *, UIFont *> *made;
    static NSMutableSet<UIFont *> *ours;
    if (!made) {
        made = [NSMutableDictionary dictionary];
        ours = [NSMutableSet set];
    }
    if ([ours containsObject:font]) return font;
    UIFont *styled = made[font];
    if (!styled) {
        made[font] = styled = type(font);
        [ours addObject:styled];
    }
    return styled;
}

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@end

void SGRLookInkGlyph(UIView *view, UIColor *ink) {
    static char kInkKey;
    if (!view || objc_getAssociatedObject(view, &kInkKey) == ink) return;
    objc_setAssociatedObject(view, &kInkKey, ink, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CAFilter *filter = ink ? [NSClassFromString(@"CAFilter") filterWithType:@"multiplyColor"] : nil;
    [filter setValue:(id)ink.CGColor forKey:@"inputColor"];
    view.layer.filters = filter ? @[filter] : nil;
}

void SGRLookInkFlat(UIView *view, UIColor *ink) {
    static char kFlatKey;
    if (!view || (view.layer.filters.count && objc_getAssociatedObject(view, &kFlatKey) == ink)) return;
    objc_setAssociatedObject(view, &kFlatKey, ink, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat r = 0, g = 0, b = 0;
    [ink getRed:&r green:&g blue:&b alpha:NULL];
    const float matrix[20] = {0, 0, 0, (float)r, 0,  0, 0, 0, (float)g, 0,  0, 0, 0, (float)b, 0,  0, 0, 0, 1, 0};
    id filter = SGFilterOfType(@"colorMatrix");
    [filter setValue:[NSValue valueWithBytes:matrix objCType:"{CAColorMatrix=ffffffffffffffffffff}"] forKey:@"inputColorMatrix"];
    view.layer.filters = filter ? @[filter] : nil;
}
