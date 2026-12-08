#pragma once
#import <Foundation/Foundation.h>

static inline BOOL SGSpotifyUses92Architecture(void) {
    static BOOL uses92;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 9.2.0 and every version after it: product state comes from nebula and the settings from the remote config resolver.
        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        uses92 = version && [version compare:@"9.2.0" options:NSNumericSearch] != NSOrderedAscending;
    });
    return uses92;
}
