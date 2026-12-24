// The preview cards of Home (a video, an episode or a playlist playing as Home scrolls) taken out of the feed as it
// arrives, before Spotify builds them, when the look that runs hides them (HomePreviews.m of Native/ and Redesigned/).
//
// Both looks hide a section by making its cell 0 tall, which brings the next one on screen in the same layout pass.
// With 23 previews among 31 sections (85 of 90 under Podcasts; a Free account, 9.1.90, 2026-12-23) the list made all of
// them at once, some before Spotify had their data, and a check of Spotify's own then ended the app: "Failed to get values
// for input 'spotify:episode:…': the request is not ready yet". It came mostly at launch, as a fresh feed took the place
// of a saved one. The counts are the redesign's; the native look hid its previews the same way.
#import "Core/SGCore.h"
#import "AdBlock.h"
#import "Protobuf.h"

// The kinds of a Section that Spotify draws as a medium density card: field 4 holds a video or an episode, field 6 a
// playlist or an album with the songs it plays.
static const uint32_t kPreview = 4, kMusicPreview = 6;

// Whether the feeds Spotify has saved came with the previews taken out, in either look: they share the saved feeds.
#define SGKeyHomeSavedWithout @"spotifyglass.home.savedWithoutPreviews"
#define SGKeyHomeSavedWithoutWas @"spotifyglass.redesign.home.savedWithoutPreviews"

static BOOL hidesPreviews(void) {
    return SGHomeHidesPreviews() || SGRHomeHidesPreviews();
}

BOOL SGHomeHidesFeedSections(NSURL *url) {
    NSString *path = url.path.lowercaseString;
    // Music > Following keeps its cards.
    return [path containsString:@"/casita/v1/home/"] && ![path hasSuffix:@"/music-following-chip"] && hidesPreviews();
}

void SGHomeCheckSavedFeeds(void) {
    SGMigrateKey(SGKeyHomeSavedWithoutWas, SGKeyHomeSavedWithout);
    BOOL without = hidesPreviews();
    if (SGHidden(SGKeyHomeSavedWithout) == without) return;
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    BOOL gone = [NSFileManager.defaultManager removeItemAtURL:[caches URLByAppendingPathComponent:@"home-response-cache"] error:NULL];
    SGSetEnabled(SGKeyHomeSavedWithout, without);
    SGLog(@"home: previews %@ now, saved feeds %@", without ? @"hidden" : @"kept", gone ? @"dropped" : @"not there");
}

BOOL SGHomeHidesFeedSection(NSData *section) {
    for (SGPBField *field in SGPBParse(section)) {
        if (field.wire != 2 || (field.number != kPreview && field.number != kMusicPreview)) continue;
        // The DJ's card has a switch of its own.
        return [field.payload rangeOfData:[@"37i9dQZF1EYkqdzj48dyYq" dataUsingEncoding:NSUTF8StringEncoding]
                                  options:0 range:NSMakeRange(0, field.payload.length)].location == NSNotFound;
    }
    return NO;
}
