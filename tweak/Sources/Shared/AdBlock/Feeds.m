// Ad sections taken out of the feeds Home, Search and the page under the player are built from
// (EeveeSpotify's BrowsitaSectionStripper). A feed is one container field of sections, each a
// field 1 message; a section goes when an identifier in it names an ad, or a promotion and a surface for it. Text people
// read never counts: "Marquee Moon" is an album. Identifiers have no space in them and titles mostly do, so a title of one
// word ("Marquee") still counts as an identifier, and an ad named only in a sentence stays.
#import "Core/SGCore.h"
#import "AdBlock.h"
#import "Protobuf.h"

static const char *const hardMarkers[] = {
    "spotify:ad:", "ad-formats", "advertisement", "brand-ad", "sponsored", "marquee", "promoted", "home-ads",
    "adsproduct", "leavebehind", "leave-behind", "premium-upsell", "premium_upsell", "premiumupsell",
    "referralsupsellcard",
};
static const char *const intentMarkers[] = {
    "upsell", "upgrade", "subscribe", "premium", "promo", "promotion", "marketing", "offer",
};
static const char *const surfaceMarkers[] = {
    "banner", "card", "popup", "pop-up", "sheet", "interstitial", "promotion", "promo",
};
// The filter chips of Search carry "browse" and "chip" in their ids and are never the ad.
static const char *const keepMarkers[] = {"filter", "chip", "pillar", "browse:chips"};

#define COUNT(list) (sizeof(list) / sizeof(list[0]))

// The markers are lower case, and each section is lowered once for all of them.
static BOOL containsAny(const char *text, size_t length, const char *const markers[], size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (memmem(text, length, markers[i], strlen(markers[i]))) return YES;
    }
    return NO;
}

static BOOL isControl(uint8_t byte) { return byte < 0x20 || byte == 0x7f; }
static BOOL isSpace(uint8_t byte) { return byte == ' ' || byte == '\t' || byte == '\n' || byte == '\r'; }

static void addLowered(NSMutableData *found, const uint8_t *bytes, size_t length) {
    size_t at = found.length;
    [found increaseLengthBy:length + 1];
    char *line = (char *)found.mutableBytes + at;
    for (size_t i = 0; i < length; i++) line[i] = tolower(bytes[i]);
    line[length] = '\n';
}

// Every identifier in a field's payload, lower case, a line each. The wire does not say whether a payload is text or a
// message, so one that reads as a message is walked into even when it could be text: the length before a long string is
// itself a printable byte, and an id beside a title would else pass for one sentence.
static void addIdentifiers(NSMutableData *found, NSData *payload) {
    const uint8_t *bytes = payload.bytes;
    size_t length = payload.length;
    if (!length) return;
    BOOL spaces = NO, controls = NO;
    for (size_t i = 0; i < length; i++) {
        if (isSpace(bytes[i])) spaces = YES;
        else if (isControl(bytes[i])) controls = YES;
    }
    if (!spaces && !controls) {
        addLowered(found, bytes, length);
        return;
    }
    NSArray<SGPBField *> *fields = SGPBParse(payload);
    if (fields) {
        for (SGPBField *field in fields) if (field.wire == 2) addIdentifiers(found, field.payload);
        return;
    }
    if (!controls) return;   // a title or a sentence
    // Neither: each run of printable bytes with no space in it.
    for (size_t i = 0; i < length;) {
        size_t from = i;
        BOOL space = NO;
        for (; i < length && !isControl(bytes[i]); i++) if (bytes[i] == ' ') space = YES;
        if (i > from && !space) addLowered(found, bytes + from, i - from);
        if (i == from) i++;
    }
}

static BOOL adSection(NSData *section) {
    // An ad's own address is never read by people, so it counts inside other text too.
    if (memmem(section.bytes, section.length, "spotify:ad:", strlen("spotify:ad:"))) return YES;
    NSMutableData *found = [NSMutableData data];
    @autoreleasepool { addIdentifiers(found, section); }
    const char *text = found.bytes;
    size_t length = found.length;
    return containsAny(text, length, hardMarkers, COUNT(hardMarkers))
        || (!containsAny(text, length, keepMarkers, COUNT(keepMarkers))
            && containsAny(text, length, intentMarkers, COUNT(intentMarkers))
            && containsAny(text, length, surfaceMarkers, COUNT(surfaceMarkers)));
}

NSData *SGStripFeed(NSURL *url, NSData *body, BOOL ads) {
    BOOL home = SGHomeHidesFeedSections(url);
    if (!ads && !home) return nil;
    NSMutableArray<SGPBField *> *fields = SGPBParse(body);
    SGPBField *container = fields.firstObject;
    if (container.number != 1 || container.wire != 2) return nil;
    NSMutableArray<SGPBField *> *sections = SGPBParse(container.payload);
    if (!sections) return nil;
    NSMutableArray<SGPBField *> *kept = [NSMutableArray array];
    NSUInteger seen = 0, stopped = 0, hidden = 0;
    for (SGPBField *section in sections) {
        if (section.number != 1 || section.wire != 2) return nil;
        seen++;
        if (ads && adSection(section.payload)) stopped++;
        else if (home && SGHomeHidesFeedSection(section.payload)) hidden++;
        else [kept addObject:section];
    }
    if (ads) SGAdBlockAddCounts(@"Feed sections", seen, stopped);
    if (kept.count == sections.count) return nil;
    SGLog(@"dropped %lu of %lu feed sections, %lu of them Home previews", (unsigned long)(sections.count - kept.count),
          (unsigned long)sections.count, (unsigned long)hidden);
    container.payload = SGPBSerialize(kept);
    return SGPBSerialize(fields);
}
