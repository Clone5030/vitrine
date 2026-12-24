#import <objc/message.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRAccentSwatches.h"
#import "Redesigned/Kit/SGRBackdropLuma.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Theme/AppLook.h"
#import "TabBarColor.h"
#import "TabBarInk.h"

static NSInteger colorRGB(void) {
    NSInteger stored = SGInt(SGRKeyTabBarColor, SGRGlassColorNone);
    if (stored == SGRGlassColorAccent) stored = SGRAccentRGB();
    return stored < 0 || stored > 0xFFFFFF || SGBelowiOS26() || SGRLookNow() ? SGRGlassColorNone : stored;
}

// The same object for the same color, so the bar's passes can tell that nothing changed.
UIColor *SGRTabBarColor(void) {
    static NSInteger madeFor = SGRGlassColorNone;
    static UIColor *made;
    NSInteger rgb = colorRGB();
    if (rgb < 0) return nil;
    if (!made || rgb != madeFor) made = SGColorRGB(rgb);
    madeFor = rgb;
    return made;
}

UIColor *SGRTabBarInk(void) {
    NSInteger rgb = colorRGB();
    if (rgb < 0) return nil;
    return SGRBlackReadsBetter(rgb) ? UIColor.blackColor : UIColor.whiteColor;
}

UIUserInterfaceStyle SGRTabBarStyle(void) {
    return SGRTabBarInk() == UIColor.blackColor ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

void SGRInkTabBar(UITabBar *bar) {
    UIColor *ink = SGRTabBarInk();
    bar.tintColor = ink ?: SGRAccent();
    UIUserInterfaceStyle style = SGRTabBarStyle();
    if (bar.overrideUserInterfaceStyle != style) bar.overrideUserInterfaceStyle = style;
}

UIColor *SGRBarTint(void) {
    static UIColor *tint;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (SGBelowiOS26() || SGRLookNow()) return;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [(UIColor *)[SGGlassEffect() valueForKey:@"tintColor"] getRed:&r green:&g blue:&b alpha:&a];
        CGFloat under = a * (1 - SGRBarDim), alpha = SGRBarDim + under;
        tint = [UIColor colorWithRed:r * under / alpha green:g * under / alpha blue:b * under / alpha alpha:alpha];
    });
    return tint;
}

void SGRTintBarGlass(UIView *pane) {
    static char kTintedKey;
    // A pane switched off (SGRShowGlass) has no effect to change, and is looked at again once it shows.
    if (!SGRBarTint() || ![pane isKindOfClass:UIVisualEffectView.class]) return;
    BOOL bright = SGRBrightBehind(pane, ^(UIView *view) { SGRTintBarGlass(view); });
    UIVisualEffectView *glass = (UIVisualEffectView *)pane;
    NSNumber *was = objc_getAssociatedObject(pane, &kTintedKey);
    if (!glass.effect || (was ? was.boolValue == bright : !bright)) return;
    objc_setAssociatedObject(pane, &kTintedKey, @(bright), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIVisualEffect *effect = SGGlassEffect();
    if (bright) [effect setValue:SGRBarTint() forKey:@"tintColor"];
    [UIView animateWithDuration:pane.window ? 0.25 : 0 animations:^{ glass.effect = effect; }];
}

void (^SGRPlatterTinted)(void);

UIColor *SGRTabBarGlassTint(UIView *platter) {
    UIColor *picked = SGRTabBarColor();
    if (picked && platter) SGRStopBehind(platter);
    if (picked || !SGRBarTint()) return picked;
    static UIColor *dark;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dark = [UIColor colorWithWhite:0 alpha:SGRBarDim]; });
    return SGRBrightBehind(platter, ^(UIView *view) {
        SGRTintTabBarPlatter(view);
        if (SGRPlatterTinted) SGRPlatterTinted();
    }) ? dark : nil;
}

UIView *SGRTabBarPlatter(UIView *bar) {
    if (!bar) return nil;
    return SGFirstView(bar, ^BOOL(UIView *v) {
        return !v.hidden && v.alpha >= 0.01 && SGClassNamed(v.class, @"PlatterView");
    });
}

void SGRTintTabBarPlatter(UIView *platter) {
    static char kTintKey;
    if (!platter) return;
    UIColor *color = SGRTabBarGlassTint(platter);
    if ((!color && !objc_getAssociatedObject(platter, &kTintKey))) return;
    // -[UIView _background] is the _UIViewGlass UIKit draws the platter with (UIKitCore, iOS 27.0).
    SEL get = NSSelectorFromString(@"_background"), set = NSSelectorFromString(@"_setBackground:");
    id glass = [platter respondsToSelector:get] ? ((id (*)(id, SEL))objc_msgSend)(platter, get) : nil;
    if (![glass respondsToSelector:@selector(setTintColor:)] || ![platter respondsToSelector:set]) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ SGLog(@"tab bar: no glass to tint on %@ (%@)", platter.class, [glass class]); });
        return;
    }
    UIColor *now = ((UIColor *(*)(id, SEL))objc_msgSend)(glass, @selector(tintColor));
    if (now == color || [now isEqual:color]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(glass, @selector(setTintColor:), color);
    ((void (*)(id, SEL, id))objc_msgSend)(platter, set, glass);
    objc_setAssociatedObject(platter, &kTintKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
