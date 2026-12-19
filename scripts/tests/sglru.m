// clang -fobjc-arc -framework Foundation -I tweak/Sources scripts/tests/sglru.m tweak/Sources/Core/SGLRU.m -o /tmp/sglru && /tmp/sglru
#include <assert.h>
#import "Core/SGLRU.h"

int main(void) {
    @autoreleasepool {
        // The least recently used goes; a read marks a key used.
        SGLRU<NSString *, NSNumber *> *t = [[SGLRU alloc] initWithLimit:2];
        t[@"a"] = @1; t[@"b"] = @2;
        (void)t[@"a"];
        t[@"c"] = @3;
        assert(t[@"a"] && !t[@"b"] && t[@"c"]);

        // The playing track stays, in each key form the tables use, however long ago it was used.
        SGLRUSetPlaying(@"P");
        SGLRU<NSString *, NSNumber *> *forms = [[SGLRU alloc] initWithLimit:3];
        forms[@"P"] = @1; forms[@"spotify:track:P"] = @2; forms[@"P|en|"] = @3;
        for (int i = 0; i < 10; i++) forms[[NSString stringWithFormat:@"x%d", i]] = @(i);
        assert(forms[@"P"] && forms[@"spotify:track:P"] && forms[@"P|en|"]);
        assert(forms.count == 4);   // over its limit only by what it must keep

        // Once another track plays, the old one may go.
        SGLRUSetPlaying(@"Q");
        forms[@"y"] = @0;
        assert(forms.count == 3);
        SGLRUSetPlaying(nil);
    }
    return 0;
}
