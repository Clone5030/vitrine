#pragma once
#import <Foundation/Foundation.h>

static inline BOOL SGSpotifyUses922Architecture(void) {
    static BOOL uses922;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uses922 = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"9.2.2"];
    });
    return uses922;
}
