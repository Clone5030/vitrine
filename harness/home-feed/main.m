#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/AdBlock/Protobuf.h"

static BOOL redesigned = YES, previews = NO, nativeHides = NO;
static NSUInteger counted;
BOOL SGRedesignedUI(void) { return redesigned; }
BOOL SGNativeUI(void) { return !redesigned; }
BOOL SGHidden(NSString *key) {
    if ([key isEqualToString:@"spotifyglass.hide.homePreviews"]) return nativeHides;
    return [key isEqualToString:@"spotifyglass.redesign.home.previews"] ? previews : [NSUserDefaults.standardUserDefaults boolForKey:key];
}
void SGSetEnabled(NSString *key, BOOL on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:key]; }
void SGMigrateKey(NSString *from, NSString *to) {}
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

// The feeds Spotify saved go once when the native switch goes on, and once when it goes off.
static void savedFeeds(void) {
    NSString *mark = @"spotifyglass.home.savedWithoutPreviews";
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *caches = [files URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *saved = [caches URLByAppendingPathComponent:@"home-response-cache"];
    SGSetEnabled(mark, NO);
    BOOL on[] = {NO, YES, YES, NO}, kept[] = {YES, NO, YES, NO};
    for (int i = 0; i < 4; i++) {
        [files createDirectoryAtURL:saved withIntermediateDirectories:YES attributes:nil error:NULL];
        nativeHides = on[i];
        SGHomeCheckSavedFeeds();
        BOOL there = [files fileExistsAtPath:saved.path];
        printf("%s  native saved feeds, launch %d\n", there == kept[i] ? "ok  " : "FAIL", i + 1);
        if (there != kept[i]) failed++;
    }
    [files removeItemAtURL:saved error:NULL];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:mark];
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
        // Titles name no ad; identifiers do. An item is its component's id, its URI and its title.
        SGPBField *(^item)(NSString *, NSString *, NSString *) = ^(NSString *component, NSString *uri, NSString *title) {
            return SGPBBytes(1, SGPBSerialize(@[SGPBBytes(1, SGPBSerialize(@[SGPBString(1, @"spotify:section:x")])),
                SGPBBytes(3, SGPBSerialize(@[SGPBString(4, component), SGPBString(5, uri), SGPBString(6, title)]))]));
        };
        NSString *shelfCard = @"home-shelf-card-of-a-standard-size", *uri = @"spotify:album:4eLPsYPBmXABThSJ821sqY";
        SGPBField *marquee = item(shelfCard, uri, @"Marquee Moon"), *offer = item(shelfCard, uri, @"Premium Offer Card");
        SGPBField *longTitle = item(shelfCard, uri, @"Promoted to Heaven, Sponsored by the Devil");
        same(@"an album named Marquee Moon stays", SGStripFeed(home, feed(@[marquee, shelf]), YES), nil);
        same(@"a playlist named Premium Offer Card stays", SGStripFeed(home, feed(@[offer, shelf]), YES), nil);
        same(@"a long title stays", SGStripFeed(home, feed(@[longTitle, shelf]), YES), nil);
        same(@"an ad's component goes, whatever its title", SGStripFeed(home, feed(@[item(@"marquee-card", uri, @"New Music For You"), shelf]), YES), feed(@[shelf]));
        same(@"a promotion's component goes", SGStripFeed(home, feed(@[item(@"premium-offer-card", uri, @"Go Further"), shelf]), YES), feed(@[shelf]));
        // Tags 4 to 6 and lengths past 31 are printable bytes: this item's three strings make one run with spaces in it.
        same(@"an ad's long id beside a long title goes", SGStripFeed(home, feed(@[item(@"home-sponsored-shelf-of-a-standard-size", uri,
             @"New Music For You, Picked by Our Editors"), shelf]), YES), feed(@[shelf]));
        same(@"a message Any names by type goes", SGStripFeed(home, feed(@[item(@"type.googleapis.com/spotify.home.MarqueeSection", uri, @"Hello There"), shelf]), YES),
             feed(@[shelf]));
        same(@"an ad's address inside other text goes", SGStripFeed(home, feed(@[item(shelfCard, uri, @"{\"to\": \"spotify:ad:1\"}"), shelf]), YES), feed(@[shelf]));
        previews = YES;
        same(@"previews switched on stay", SGStripFeed(home, mixed, NO), nil);
        same(@"and ads still go", SGStripFeed(home, feed(@[video, ad]), YES), feed(@[video]));
        previews = NO;
        nativeHides = YES;
        same(@"the native switch is not the redesign's", SGStripFeed(home, feed(@[shelf, video]), NO), feed(@[shelf]));
        previews = YES;
        same(@"nor hides there what the redesign keeps", SGStripFeed(home, mixed, NO), nil);
        redesigned = NO;
        same(@"the native look takes them out with its switch on", SGStripFeed(home, mixed, NO), feed(@[shortcuts, shelf, dj]));
        same(@"but not of Music > Following", SGStripFeed(at(@"/casita/v1/home/music-following-chip"), mixed, NO), nil);
        previews = nativeHides = NO;
        same(@"and keeps them with it off", SGStripFeed(home, mixed, NO), nil);
        savedFeeds();
    }
    printf("%d failed\n", failed);
    return failed != 0;
}
