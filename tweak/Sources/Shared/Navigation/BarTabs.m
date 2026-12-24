#import "BarTabs.h"
#import <objc/runtime.h>

NSString *const SGBarTabKeyID = @"id";
NSString *const SGBarTabKeyTitle = @"title";
NSString *const SGBarTabKeyURI = @"uri";

BOOL (^SGBarTabOpen)(NSString *ident);

static char kIdentKey;
static NSMapTable<NSString *, UIView *> *sg_tabs;

void SGBarTabPlaced(NSString *ident, UIView *item) {
    if ([SGBarTabID(item) isEqualToString:ident] && [sg_tabs objectForKey:ident] == item) return;
    if (!sg_tabs) sg_tabs = [NSMapTable strongToWeakObjectsMapTable];
    [sg_tabs setObject:item forKey:ident];
    objc_setAssociatedObject(item, &kIdentKey, ident, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

UIView *SGBarTab(NSString *ident) {
    UIView *item = ident ? [sg_tabs objectForKey:ident] : nil;
    return item.superview ? item : nil;
}

NSString *SGBarTabID(UIView *item) {
    return item ? objc_getAssociatedObject(item, &kIdentKey) : nil;
}

NSArray<NSDictionary *> *SGBarTabsWithPage(NSArray<NSDictionary *> *shown) {
    NSMutableArray<NSDictionary *> *tabs = [NSMutableArray array];
    for (NSDictionary *tab in shown) {
        NSString *ident = tab[SGBarTabKeyID], *uri = tab[SGBarTabKeyURI];
        if ([ident isEqualToString:@"tab:create"] || [ident isEqualToString:@"tab:upsell"]) continue;
        if ([uri hasPrefix:@"spotify:create-menu"] || [uri hasPrefix:@"spotify:now-playing"]) continue;
        [tabs addObject:tab];
    }
    return tabs;
}
