#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/AdBlock/Protobuf.h"

static BOOL redesigned = YES, previews = NO;
static NSUInteger counted;
BOOL SGRedesignedUI(void) { return redesigned; }
BOOL SGHidden(NSString *key) {
    return [key isEqualToString:@"spotifyglass.redesign.home.previews"] ? previews : [NSUserDefaults.standardUserDefaults boolForKey:key];
}
void SGSetEnabled(NSString *key, BOOL on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:key]; }
void SGAdBlockAddCounts(NSString *label, NSUInteger seen, NSUInteger stopped) { counted += stopped; }

static NSURL *at(NSString *path) { return [NSURL URLWithString:[@"https://spclient.example:443" stringByAppendingString:path]]; }

// A Section: its info in field 1, its content in the field of its kind.
static SGPBField *section(uint32_t kind, NSString *text) {
    return SGPBBytes(1, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBString(1, @"spotify:section:x")])),
                                        SGPBBytes(kind, SGPBSerialize(@[SGPBString(2, text)]))]));
}
static NSData *feed(NSArray<SGPBField *> *sections) {
    return SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(sections)), SGPBString(2, @"traits"), SGPBString(999, @"debug")]);
}

static int failed;
static void same(NSString *what, NSData *got, NSData *want) {
    BOOL ok = got == want || [got isEqual:want];
    printf("%s  %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failed++;
}

int main(void) {
    @autoreleasepool {
        NSURL *home = at(@"/casita/v1/home/default?timezone=x");
        SGPBField *shortcuts = section(2, @"spotify:album:a"), *shelf = section(3, @"spotify:playlist:b");
        SGPBField *video = section(4, @"spotify:episode:c"), *playlist = section(6, @"spotify:playlist:d");
        SGPBField *dj = section(6, @"spotify:playlist:37i9dQZF1EYkqdzj48dyYq"), *ad = section(3, @"spotify:ad:e");
        NSData *mixed = feed(@[shortcuts, video, shelf, playlist, dj]);
        same(@"both kinds of preview go, the rest and the DJ stay", SGStripFeed(home, mixed, NO), feed(@[shortcuts, shelf, dj]));
        same(@"the other filters of Home too", SGStripFeed(at(@"/casita/v1/home/podcasts-chip"), mixed, NO), feed(@[shortcuts, shelf, dj]));
        same(@"Music > Following is left alone", SGStripFeed(at(@"/casita/v1/home/music-following-chip?x=1"), mixed, NO), nil);
        same(@"Search is left alone", SGStripFeed(at(@"/browsita/v1/browse"), mixed, NO), nil);
        same(@"nothing to take out", SGStripFeed(home, feed(@[shortcuts, shelf]), NO), nil);
        same(@"an ad stays with Hide ads off", SGStripFeed(home, feed(@[ad, video]), NO), feed(@[ad]));
        same(@"no ad counted with Hide ads off", @(counted).stringValue.length == 1 && !counted ? mixed : nil, mixed);
        same(@"ads and previews together", SGStripFeed(home, feed(@[shortcuts, ad, video]), YES), feed(@[shortcuts]));
        same(@"a preview is not counted as an ad", counted == 1 ? mixed : nil, mixed);
        same(@"bytes that are no feed", SGStripFeed(home, [@"{\"a\":1}" dataUsingEncoding:NSUTF8StringEncoding], NO), nil);
        same(@"an empty reply", SGStripFeed(home, NSData.data, NO), nil);
        previews = YES;
        same(@"previews switched on stay", SGStripFeed(home, mixed, NO), nil);
        same(@"and ads still go", SGStripFeed(home, feed(@[video, ad]), YES), feed(@[video]));
        previews = NO;
        redesigned = NO;
        same(@"the native look keeps them", SGStripFeed(home, mixed, NO), nil);
    }
    printf("%d failed\n", failed);
    return failed != 0;
}
