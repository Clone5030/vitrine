// Ad components taken out of the Hub JSON Home, Browse and Search pages are built from, before
// the builder renders them (EeveeSpotify's HubsAdBlocker). A component is an ad when its
// namespace, name, id, type or the keys of its metadata, logging or custom dictionaries say so;
// its title never counts, "Billboard Hot 100" is a playlist. The plain ad words go with the ads
// switch, a promotion word next to a surface word with the upsells one.
#import "Core/SGCore.h"
#import "AdBlock.h"

// Bare "ad" and "ads" are absent on purpose: as substrings they hit made-for-you and release-radar.
static NSString *const adWords[] = {
    @"upsell", @"campaign", @"promoted", @"billboard", @"interstitial", @"marquee",
    @"leavebehind", @"leave-behind", @"displayad", @"display-ad", @"fullbleed", @"full-bleed", @"leaderboard",
    @"advertisement", @"sponsor", @"native-ad", @"mobile-ads", @"on-surface", @"onsurface", @"search-ad", @"home-ad",
    @"ad-card", @"ad-shelf", @"ad-row", @"ad-item", @"upgrade-component",
};
static NSString *const intentWords[] = {@"premium", @"upgrade", @"offer", @"marketing", @"promo", @"promotion", @"subscribe", @"subscription"};
static NSString *const surfaceWords[] = {@"banner", @"card", @"popup", @"pop-up", @"sheet", @"overlay", @"component", @"message"};

#define COUNT(list) (sizeof(list) / sizeof(list[0]))

static BOOL ads, upsells;

static BOOL containsAny(NSString *text, NSString *const words[], size_t count) {
    for (size_t i = 0; i < count; i++) {
        if ([text containsString:words[i]]) return YES;
    }
    return NO;
}

static BOOL adWord(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return NO;
    text = text.lowercaseString;
    if (ads && containsAny(text, adWords, COUNT(adWords))) return YES;
    return upsells && containsAny(text, intentWords, COUNT(intentWords)) && containsAny(text, surfaceWords, COUNT(surfaceWords));
}

static BOOL anyKey(NSDictionary *dictionary) {
    if (![dictionary isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *key in dictionary) {
        if (adWord(key)) return YES;
    }
    return NO;
}

static NSString *const flagKeys[] = {@"ad", @"is_ad", @"is_sponsored"};
static NSString *const childKeys[] = {@"children", @"rows", @"body"};

static BOOL isAd(NSDictionary *component) {
    id kind = component[@"component"];
    if ([kind isKindOfClass:NSDictionary.class]) {
        NSString *ns = kind[@"namespace"], *name = kind[@"name"];
        if (adWord(ns) || adWord(name)) return YES;
        // No ad word has a ':', so in two strings the joined form only adds an intent word in one next to a
        // surface word in the other; a part that is not a string is matched on its description, as before.
        BOOL strings = (!ns || [ns isKindOfClass:NSString.class]) && (!name || [name isKindOfClass:NSString.class]);
        if ((upsells || !strings) && adWord([NSString stringWithFormat:@"%@:%@", ns, name])) return YES;
    } else if (adWord(kind)) {
        return YES;
    }
    if (adWord(component[@"id"]) || adWord(component[@"type"])) return YES;
    NSDictionary *metadata = component[@"metadata"];
    if ([metadata isKindOfClass:NSDictionary.class]) {
        for (size_t i = 0; i < COUNT(flagKeys); i++) {
            id flag = metadata[flagKeys[i]];
            if ([flag respondsToSelector:@selector(boolValue)] && [flag boolValue]) return YES;
        }
    }
    if (anyKey(metadata) || anyKey(component[@"custom"])) return YES;
    NSDictionary *logging = component[@"logging"];
    return [logging isKindOfClass:NSDictionary.class] && (adWord(logging[@"type"]) || anyKey(logging));
}

// The same array when no ad was found in it, so a page without ads is passed on as it came.
static NSArray *filtered(NSArray *components, NSUInteger *seenOut, NSUInteger *stoppedOut) {
    if (![components isKindOfClass:NSArray.class]) return components;
    NSMutableArray *kept = nil;
    NSUInteger index = 0;
    for (NSDictionary *component in components) {
        if (![component isKindOfClass:NSDictionary.class]) {
            if (kept) [kept addObject:component];
            index++;
            continue;
        }
        (*seenOut)++;
        if (isAd(component)) {
            (*stoppedOut)++;
            SGLog(@"dropped page component %@", component[@"id"] ?: component[@"component"]);
            if (!kept) kept = [[components subarrayWithRange:NSMakeRange(0, index)] mutableCopy];
            index++;
            continue;
        }
        NSMutableDictionary *copy = nil;
        for (size_t i = 0; i < COUNT(childKeys); i++) {
            id children = component[childKeys[i]];
            id left = children ? filtered(children, seenOut, stoppedOut) : nil;
            if (left == children) continue;
            if (!copy) copy = [component mutableCopy];
            copy[childKeys[i]] = left;
        }
        if (copy && !kept) kept = [[components subarrayWithRange:NSMakeRange(0, index)] mutableCopy];
        if (kept) [kept addObject:copy ?: component];
        index++;
    }
    return kept ?: components;
}

%hook HUBViewModelBuilderImplementation
- (void)addJSONDictionary:(NSDictionary *)dictionary {
    if (![dictionary isKindOfClass:NSDictionary.class]) {
        %orig;
        return;
    }
    NSUInteger seen = 0, stopped = 0;
    NSMutableDictionary *copy = nil;
    for (NSString *key in @[@"body", @"overlays", @"sections"]) {
        id value = dictionary[key];
        if (!value) continue;
        id next = filtered(value, &seen, &stopped);
        if (next != value) {
            if (!copy) copy = [dictionary mutableCopy];
            copy[key] = next;
        }
    }
    NSDictionary *header = dictionary[@"header"];
    if ([header isKindOfClass:NSDictionary.class]) {
        if (isAd(header)) {
            stopped++;
            if (!copy) copy = [dictionary mutableCopy];
            [copy removeObjectForKey:@"header"];
        } else if (header[@"children"]) {
            id children = header[@"children"];
            id next = filtered(children, &seen, &stopped);
            if (next != children) {
                NSMutableDictionary *headerCopy = [header mutableCopy];
                headerCopy[@"children"] = next;
                if (!copy) copy = [dictionary mutableCopy];
                copy[@"header"] = headerCopy;
            }
        }
    }
    SGAdBlockAddCounts(@"Page components", seen, stopped);
    %orig(copy ?: dictionary);
}
%end

%ctor {
    ads = SGHidden(SGKeyHideAds);
    upsells = SGHidden(SGKeyHideUpsells);
    if (!ads && !upsells) return;
    %init;
    SGRequireClasses(@[@"HUBViewModelBuilderImplementation"]);
}
