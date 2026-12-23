// Home redesign: the preview cards (a video, an episode or a playlist playing as Home scrolls) taken out of the feed as
// it arrives, before Spotify builds them.
//
// HomeSections.x hides a section by making its cell 0 tall, which brings the next one on screen in the same layout pass.
// With 23 previews among 31 sections (85 of 90 under Podcasts; a Free account, 9.1.90, 2026-12-23) the list made all of
// them at once, some before Spotify had their data, and a check of Spotify's own then ended the app: "Failed to get values
// for input 'spotify:episode:…': the request is not ready yet". It came mostly at launch, as a fresh feed took the place
// of a saved one. HomeSections.x still hides the previews that come under a heading.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/AdBlock/Protobuf.h"
#import "Home.h"

// The kinds of a Section that Spotify draws as a medium density card: field 4 holds a video or an episode, field 6 a
// playlist or an album with the songs it plays.
static const uint32_t kPreview = 4, kMusicPreview = 6;

// Whether the feeds Spotify has saved came with the previews taken out.
#define kSavedWithout @"spotifyglass.redesign.home.savedWithoutPreviews"

static BOOL hidesPreviews(void) {
    return SGRedesignedUI() && !SGHidden(SGRKeyHomePreviews);
}

BOOL SGRHomeHidesFeedSections(NSURL *url) {
    NSString *path = url.path.lowercaseString;
    // Music > Following keeps its cards (SGRHomeFollowingFeed).
    return [path containsString:@"/casita/v1/home/"] && ![path hasSuffix:@"/music-following-chip"] && hidesPreviews();
}

void SGRHomeCheckSavedFeeds(void) {
    BOOL without = hidesPreviews();
    if (SGHidden(kSavedWithout) == without) return;
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    BOOL gone = [NSFileManager.defaultManager removeItemAtURL:[caches URLByAppendingPathComponent:@"home-response-cache"] error:NULL];
    SGSetEnabled(kSavedWithout, without);
    SGLog(@"redesign home: previews %@ now, saved feeds %@", without ? @"hidden" : @"kept", gone ? @"dropped" : @"not there");
}

BOOL SGRHomeHidesFeedSection(NSData *section) {
    for (SGPBField *field in SGPBParse(section)) {
        if (field.wire != 2 || (field.number != kPreview && field.number != kMusicPreview)) continue;
        // The DJ's card has a switch of its own.
        return [field.payload rangeOfData:[@"37i9dQZF1EYkqdzj48dyYq" dataUsingEncoding:NSUTF8StringEncoding]
                                  options:0 range:NSMakeRange(0, field.payload.length)].location == NSNotFound;
    }
    return NO;
}
