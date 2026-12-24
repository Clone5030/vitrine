// From 9.2 on, the core can reload product attributes from its cache after startup.
#import "Core/SGCore.h"
#import "AdBlock.h"

// String value that should be forced for `key`, or nil if the key is not controlled here.
// NSNumber @YES/@NO values from forcedAttributes() are expressed as the string the ObjC
// getter surface expects ("1" / "0").
static NSString *sg_forcedStringForKey(NSString *key) {
    if (!key) return nil;
    static NSDictionary<NSString *, NSString *> *forced;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        forced = @{
            @"type": @"premium",
            @"catalogue": @"premium",
            @"product": @"premium",
            @"name": @"Spotify Premium",
            @"player-license": @"premium",
            @"player-license-v2": @"premium",
            @"financial-product": @"pr:premium,tc:0",
            @"ads": @"0",
            @"ab-ad-player-targeting": @"0",
            @"allow-advertising-id-transmission": @"0",
            @"restrict-advertising-id-transmission": @"1",
            @"audio-ad-frequency": @"0",
            @"video-ad-frequency": @"0",
            @"ad-formats": @"",
            @"on-demand": @"1",
            @"unrestricted": @"1",
            @"shuffle-eligible": @"1",
            @"high-bitrate": @"1",
            @"mixing-tools": @"EDIT",
            @"can_use_superbird": @"1",
            @"enable-crossfade-product-state": @"1",
            @"enable-gapless-product-state": @"1",
            @"streaming-rules": @"",
            @"previous-streaming-rules": @"",
            @"shuffle": @"0",
            @"shuffle-mode": @"0",
            @"pick-and-shuffle": @"0",
            @"forced_logout": @"",
            @"forced_logout_abroad_since": @"",
            @"force_logout": @"",
            @"logout_required": @"0",
            @"session_invalidated": @"0",
        };
    });
    return forced[key];
}

// Keys whose presence causes the client to validate state against the server or offer a trial.
static BOOL sg_isStrippedKey(NSString *key) {
    if (!key) return NO;
    static NSSet<NSString *> *stripped;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        stripped = [NSSet setWithObjects:@"payment-state", @"last-premium-activation-date",
                    @"on-demand-trial", @"on-demand-trial-in-progress", @"smart-shuffle", @"at-signal", @"feature-set-id-masked",
                    @"strider-key", @"is-eligible-for-trial", @"is-eligible-for-upsell", @"upsell-state",
                    @"ad-session-persistence", @"ad-formats-preroll-video", nil];
    });
    return [stripped containsObject:key] || [key hasPrefix:@"is-premium-eligible"];
}

// Core seed set — must exist in the dict even if the server did not supply them.
static NSArray<NSString *> *sg_seedKeys(void) {
    static NSArray<NSString *> *seeds;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        seeds = @[@"type", @"catalogue", @"product",
                  @"ads", @"on-demand", @"unrestricted", @"shuffle-eligible",
                  @"player-license", @"player-license-v2"];
    });
    return seeds;
}

static NSDictionary *sg_rewriteProductStateDict(NSDictionary *dict) {
    if (!dict) return dict;
    NSArray<NSString *> *seeds = sg_seedKeys();
    __block BOOL needsRewrite = NO;
    for (NSString *key in dict) {
        if (sg_isStrippedKey(key)) { needsRewrite = YES; break; }
        NSString *forced = sg_forcedStringForKey(key);
        if (forced && ![dict[key] isEqual:forced]) { needsRewrite = YES; break; }
    }
    if (!needsRewrite) {
        for (NSString *key in seeds) {
            if (!dict[key]) { needsRewrite = YES; break; }
        }
    }
    if (!needsRewrite) return dict;
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:dict];
    for (NSString *key in dict) {
        if (sg_isStrippedKey(key)) { [out removeObjectForKey:key]; continue; }
        NSString *forced = sg_forcedStringForKey(key);
        if (forced && ![out[key] isEqual:forced]) out[key] = forced;
    }
    for (NSString *key in seeds) {
        if (!out[key]) out[key] = sg_forcedStringForKey(key);
    }
    return [out copy];
}

@interface SGProductStateDictCache : NSObject {
@public
    NSDictionary *orig;
    NSDictionary *rewritten;
}
@end
@implementation SGProductStateDictCache
@end

static char kValuesCacheKey, kOrigValuesCacheKey;

static NSDictionary *sg_cachedRewrite(id state, const void *key, NSDictionary *dict) {
    if (!dict) return nil;
    if ([dict isKindOfClass:NSMutableDictionary.class]) return sg_rewriteProductStateDict(dict);
    SGProductStateDictCache *cache = objc_getAssociatedObject(state, key);
    if (cache && cache->orig == dict) return cache->rewritten;
    NSDictionary *rewritten = sg_rewriteProductStateDict(dict);
    cache = [SGProductStateDictCache new];
    cache->orig = dict;
    cache->rewritten = rewritten;
    objc_setAssociatedObject(state, key, cache, OBJC_ASSOCIATION_RETAIN);
    return rewritten;
}

%group SGProductStateForce

%hook SPTCoreProductState

- (void)setOriginalValues:(NSDictionary *)dict {
    objc_setAssociatedObject(self, &kValuesCacheKey, nil, OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(self, &kOrigValuesCacheKey, nil, OBJC_ASSOCIATION_RETAIN);
    %orig(sg_rewriteProductStateDict(dict));
}

- (void)setOverrides:(NSDictionary *)dict {
    objc_setAssociatedObject(self, &kValuesCacheKey, nil, OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(self, &kOrigValuesCacheKey, nil, OBJC_ASSOCIATION_RETAIN);
    %orig(sg_rewriteProductStateDict(dict));
}

- (NSString *)stringForKey:(NSString *)key {
    NSString *forced = sg_forcedStringForKey(key);
    return forced ?: %orig;
}

- (id)objectForKeyedSubscript:(NSString *)key {
    NSString *forced = sg_forcedStringForKey(key);
    return forced ?: %orig;
}

- (NSDictionary *)values {
    return sg_cachedRewrite(self, &kValuesCacheKey, %orig);
}

- (NSDictionary *)originalValues {
    return sg_cachedRewrite(self, &kOrigValuesCacheKey, %orig);
}

%end

%end

void SGActivateProductStateForce(void) {
    if (!%c(SPTCoreProductState)) {
        SGLog(@"productState: SPTCoreProductState not found, skipping hook");
        return;
    }
    %init(SGProductStateForce);
    SGLog(@"productState: SGProductStateForce active");
}
