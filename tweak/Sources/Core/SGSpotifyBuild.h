#pragma once
#import <Foundation/Foundation.h>

static inline BOOL SGSpotifyUses922Architecture(void) {
    static BOOL uses922;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 9.2.2 and every version after it (9.2.4 keeps the same delegates and product state).
        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        uses922 = version && [version compare:@"9.2.2" options:NSNumericSearch] != NSOrderedAscending;
    });
    return uses922;
}
