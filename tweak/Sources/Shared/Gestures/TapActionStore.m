// Which action each place has, and the wait that tells one tap from two.
#import "Core/SGPrefs.h"
#import "Core/SGUIMode.h"
#import "Gestures.h"
#import "TapActions.h"
#import "Shared/VitrineDJ/VitrineDJ.h"

NSString *const SGTapNowPlayingBar = @"nowPlayingBar";
static const NSTimeInterval kSecondTap = 0.3;

// One list for every place, so with nothing set a tap and a pass of the bar read one empty setting.
static NSString *const kKey = @"spotifyglass.taps", *const kPlace = @"place";
static NSString *const kKinds[] = {@"double", @"hold"};

static BOOL known(NSInteger action) {
    return (action > SGGestureNothing && action <= SGGestureLike) || (action >= SGTapSearch && action <= SGTapLyrics);
}

// The list can come from a settings file, so what has the wrong type or names no action is left out here, once for each
// list SGArray hands out (the same object until the settings change).
static NSArray<NSDictionary *> *stored(void) {
    static NSArray *read;
    static NSArray<NSDictionary *> *checked;
    NSArray *list = SGArray(kKey);
    if (list == read) return checked;
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (NSDictionary *entry in list) {
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[kPlace] isKindOfClass:NSString.class]) continue;
        NSMutableDictionary *kept = [NSMutableDictionary dictionaryWithObject:entry[kPlace] forKey:kPlace];
        for (NSUInteger kind = SGTapDouble; kind <= SGTapHold; kind++) {
            NSNumber *action = entry[kKinds[kind]];
            if ([action isKindOfClass:NSNumber.class] && known(action.integerValue)) kept[kKinds[kind]] = action;
        }
        if (kept.count > 1) [entries addObject:kept];
    }
    read = list;
    checked = entries;
    return checked;
}

BOOL SGTapAnySet(void) {
    return stored().count > 0;
}

BOOL SGTapTakesHold(NSString *place) {
    return ![place isEqualToString:@"tab:home"];
}

NSInteger SGTapPickedOf(NSString *place, SGTapKind kind) {
    if (!place || (kind == SGTapHold && !SGTapTakesHold(place))) return SGGestureNothing;
    for (NSDictionary *entry in stored()) {
        if ([entry[kPlace] isEqual:place]) return [entry[kKinds[kind]] integerValue];
    }
    return SGGestureNothing;
}

NSInteger SGTapActionOf(NSString *place, SGTapKind kind) {
    NSInteger action = SGTapPickedOf(place, kind);
    if (action == SGTapLyrics && !SGRedesignedUI()) return SGGestureNothing;
    if (action == SGTapDJ && !SGVitrineDJOn()) return SGGestureNothing;
    return action;
}

void SGSetTapAction(NSString *place, SGTapKind kind, NSInteger action) {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSMutableDictionary *mine = [NSMutableDictionary dictionaryWithObject:place forKey:kPlace];
    for (NSDictionary *entry in stored()) {
        if ([entry[kPlace] isEqual:place]) [mine addEntriesFromDictionary:entry];
        else [entries addObject:entry];
    }
    mine[kKinds[kind]] = action == SGGestureNothing ? nil : @(action);
    if (mine.count > 1) [entries addObject:mine];
    [NSUserDefaults.standardUserDefaults setObject:entries forKey:kKey];
    SGPrefsChanged();
}

NSArray<NSNumber *> *SGTapActionChoices(BOOL dj, BOOL lyrics) {
    NSMutableArray<NSNumber *> *choices = [@[@(SGGestureNothing), @(SGTapSearch), @(SGTapQueue)] mutableCopy];
    if (dj) [choices addObject:@(SGTapDJ)];
    if (lyrics) [choices addObject:@(SGTapLyrics)];
    [choices addObjectsFromArray:@[@(SGGesturePlayPause), @(SGGestureNextTrack), @(SGGesturePreviousTrack), @(SGGestureLike),
                                   @(SGGestureShuffle), @(SGGestureRepeat), @(SGGestureSeekBack), @(SGGestureSeekForward)]];
    return choices;
}

NSString *SGTapActionName(NSInteger action) {
    switch (action) {
        case SGTapSearch: return @"Search with keyboard";
        case SGTapQueue: return @"Queue";
        case SGTapDJ: return @"Start Vitrine DJ";
        case SGTapLyrics: return @"Lyrics";
    }
    return SGGestureActionNames()[known(action) ? (NSUInteger)action : SGGestureNothing];
}

#pragma mark - one tap or two

static NSString *sg_waiting;
static void (^sg_single)(void);
static NSUInteger sg_turn;

void SGTapForget(NSString *place) {
    if (![sg_waiting isEqualToString:place]) return;
    sg_waiting = nil;
    sg_single = nil;
    sg_turn++;
}

BOOL SGTapWaits(NSString *place, void (^single)(void), void (^twice)(void)) {
    NSString *before = sg_waiting;
    void (^waiting)(void) = sg_single;
    sg_waiting = nil;
    sg_single = nil;
    NSUInteger turn = ++sg_turn;
    if (before && ![before isEqualToString:place]
        && ([before isEqualToString:SGTapNowPlayingBar] || [place isEqualToString:SGTapNowPlayingBar])) waiting();
    if (!SGTapActionOf(place, SGTapDouble)) return NO;
    if ([before isEqualToString:place]) {
        SGTapPerform(place, SGTapDouble);
        if (twice) twice();
        return YES;
    }
    sg_waiting = place;
    sg_single = [single copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSecondTap * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (turn != sg_turn) return;
        sg_waiting = nil;
        sg_single = nil;
        single();
    });
    return YES;
}
