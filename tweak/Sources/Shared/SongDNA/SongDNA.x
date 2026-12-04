#import "Core/SGCore.h"
#import "Shared/AdBlock/AdBlock.h"

%ctor {
    if (!SGHidden(SGKeyFakePremium)) return;

    SGRegisterFlagForcer(NO, ^id(NSString *key) {
        if ([key isEqualToString:@"ios-songdna-featureproperties.is_song_dna_enabled"] ||
            [key isEqualToString:@"ios-home-cncontextmenu.is_song_dna_context_menu_enabled"] ||
            [key isEqualToString:@"ios-lyrics-credits.songdna_chip_enabled"] ||
            [key isEqualToString:@"ios-songdna-featureproperties.sharing_enabled"]) {
            return @YES;
        }
        return nil;
    }, nil);
}
