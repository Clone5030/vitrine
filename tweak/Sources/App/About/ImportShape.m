#import "ImportShape.h"
#import "Core/SGFileName.h"
#import "Core/SGPrefs.h"

// What a stored list or dictionary holds, by key: a list is written with its one item, a dictionary whose keys are free
// (a UID, a track) with "*", and the leaves are kText, kNumber, kEither or kFile (a name joined to a folder). A field
// not named here is let through, since nothing reads it. A key that holds a list or a dictionary needs its line here, or
// an import leaves it out.
static NSString *const kText = @"text", *const kNumber = @"number", *const kEither = @"either", *const kFile = @"file";

static NSDictionary<NSString *, id> *shapes(void) {
    static NSDictionary<NSString *, id> *shapes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *tab = @{@"id": kText, @"title": kText, @"uri": kText, @"icon": kText, @"iconSet": kText,
                              @"customTitle": kText, @"hidden": kNumber};
        NSDictionary *blocked = @{@"uri": kText, @"name": kText, @"artist": kText, @"isrc": kText};
        NSDictionary *menuRow = @{@"title": kText, @"subtitle": kText, @"identifier": kText, @"enabled": kNumber, @"checked": kNumber};
        shapes = @{
            @"spotifyglass.navbar.layout": @[tab],
            @"spotifyglass.navbar.split": @[kText],
            @"spotifyglass.redesign.navbar.layout": @[tab],
            @"spotifyglass.redesign.navbar.apart": @[tab],
            @"spotifyglass.redesign.navbar.split": @[kText],
            @"spotifyglass.lyricsProviders": @[kText],
            @"spotifyglass.lyricsOutputDelays": @[@{@"id": kText, @"name": kText, @"ms": kNumber}],
            @"spotifyglass.lyricsTrackOffsets": @{@"*": kNumber},
            @"spotifyglass.lyricsTrackOffsetOrder": @[kText],
            @"spotifyglass.pixieOfflineLyricsRefresh": @[kText],
            @"spotifyglass.lyrics.gemini.polled_ids": @[kText],
            @"spotifyglass.lyrics.gemini.polled_names": @[kText],
            @"spotifyglass.motion.editions": @{@"*": kText},
            @"spotifyglass.motion.sources": @[kText],
            @"spotifyglass.artistBlock.list": @[blocked],
            @"spotifyglass.artistBlock.songs": @[blocked],
            @"spotifyglass.audioPresets": @{@"*": @{@"*": kEither}},
            @"spotifyglass.audioOutputs": @{@"*": @{@"name": kText, @"path": kText, @"nodes": kText}},
            @"spotifyglass.audioOutputs.own": @{@"nodes": kText, @"headphone": kText, @"on": kNumber, @"left": kText,
                                                @"under": @{@"nodes": kText, @"headphone": kText, @"on": kNumber}},
            @"spotifyglass.audioBalance": @{@"*": kNumber},
            @"spotifyglass.audioOutputPresets": @{@"*": kText},
            @"spotifyglass.gestures.zones": @{@"*": @[kNumber]},
            @"spotifyglass.taps": @[@{@"place": kText, @"double": kNumber, @"hold": kNumber}],
            @"spotifyglass.localFiles.edits": @{@"*": @{@"title": kText, @"artist": kText, @"album": kText, @"cover": kFile, @"number": kNumber}},
            @"spotifyglass.localFiles.lrcLinks": @{@"*": kFile},
            @"spotifyglass.font.files": @[kFile],
            @"spotifyglass.font.file": kFile,
            @"spotifyglass.speed.songs": @[@{@"id": kText, @"speed": kNumber, @"pitch": kNumber}],
            @"spotifyglass.redesign.lyricsTextOrder": @[kText],
            @"spotifyglass.redesign.lyricsLook": @{@"*": kNumber},
            @"spotifyglass.redesign.artist.logo.white": @[kText],
            @"spotifyglass.redesign.logo.looks": @{@"*": @{@"*": kNumber}},
            @"spotifyglass.redesign.player.menuRows.pages": @[kText],
            @"spotifyglass.redesign.player.menuPageRows": @{@"*": @[kText]},
            @"spotifyglass.redesign.player.menuPlainRows2": @{@"*": @[kText]},
            @"spotifyglass.redesign.player.menuPages": @{@"*": @{@"title": kText, @"rows": @[menuRow]}},
            // One key for each kind of menu, and its quick row's beside it.
            @"spotifyglass.redesign.player.menuRows.*": @[@[menuRow]],
            @"spotifyglass.redesign.player.menuRows.*.quick": @[kText],
        };
    });
    return shapes;
}

static id shapeOf(NSString *key) {
    id shape = shapes()[key];
    if (shape || ![key hasPrefix:@"spotifyglass.redesign.player.menuRows."]) return shape;
    return shapes()[[key hasSuffix:@".quick"] ? @"spotifyglass.redesign.player.menuRows.*.quick" : @"spotifyglass.redesign.player.menuRows.*"];
}

static BOOL fits(id value, id shape) {
    BOOL text = [value isKindOfClass:NSString.class], number = [value isKindOfClass:NSNumber.class];
    if (shape == kText) return text;
    if (shape == kNumber) return number;
    if (shape == kEither) return text || number;
    if (shape == kFile) return SGIsFileName(value);
    if ([shape isKindOfClass:NSArray.class]) {
        if (![value isKindOfClass:NSArray.class]) return NO;
        for (id item in value) if (!fits(item, [shape firstObject])) return NO;
        return YES;
    }
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *field in value) {
        id inner = shape[field] ?: shape[@"*"];
        if (inner && !fits([value objectForKey:field], inner)) return NO;
    }
    return YES;
}

BOOL SGImportFits(NSString *key, id value, id current) {
    id shape = shapeOf(key);
    if (shape) return fits(value, shape);
    if (!fits(value, kEither)) return NO;
    // A flag's override answers Spotify with a number or a name, and the page writes both.
    if ([key hasPrefix:SGFlagOverridePrefix] || !fits(current, kEither)) return YES;
    return [current isKindOfClass:NSString.class] == [value isKindOfClass:NSString.class];
}
